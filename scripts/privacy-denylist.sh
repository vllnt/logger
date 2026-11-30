#!/usr/bin/env bash
#
# privacy-denylist.sh — fail when a tracked file matches a denylist pattern
# outside the allowlist.
#
# Patterns (extended regex, one per line, '#' comments; matched case-insensitively):
#   .privacy-denylist          required, tracked, structural patterns only
#   .privacy-denylist.local    optional, untracked, for names that must stay private
#   $PRIVACY_DENYLIST_EXTRA    optional, newline-separated; set it from a CI secret
# Allowlist (.privacy-allowlist): regexes matched against "path:line:token" for each
# matched token, so an allowed token never hides another match on the same line.
#
# Matched content and pattern text are never printed: CI logs of a public
# repository are public.
#
# Limits: only tracked files at the checked-out revision are scanned, not the
# commits of a pull request (gitleaks covers secret-shaped data in all history).
# UTF-16 text is not matched, and the allowlist file itself is not scanned.
#
# Exit codes: 0 clean, 1 match found, 2 misuse or invalid pattern.

set -u

cd "$(git rev-parse --show-toplevel)" || exit 2

DENY=.privacy-denylist
ALLOW=.privacy-allowlist
SELF=scripts/privacy-denylist.sh

tracked="$(mktemp)"
extra="$(mktemp)"
local_raw="$(mktemp)"
extra_raw="$(mktemp)"
patterns="$(mktemp)"
allow_patterns="$(mktemp)"
hits="$(mktemp)"
kept="$(mktemp)"
probe="$(mktemp -d)"
trap 'rm -f "$tracked" "$extra" "$local_raw" "$extra_raw" "$patterns" "$allow_patterns" "$hits" "$kept"; rm -rf "$probe"' EXIT
printf '\n' > "$probe/empty"
printf 'a b\n' > "$probe/text"

strip() { tr -d '\r' | sed -E '/^[[:space:]]*(#|$)/d'; }
# lines <file>: the file with a guaranteed final newline.
lines() { cat "$1"; printf '\n'; }

# Probes run a pattern with the engine and flags that later use it: git grep -iE for
# the denylist scan, grep -E for the allowlist filter. The two dialects differ.
# deny_probe/allow_probe <flag> <pattern> <probe file>
deny_probe() { (cd "$probe" && git grep --no-index -h -iE "$1" -e "$2" -- "$3" 2> /dev/null); }
allow_probe() { grep -E "$1" -e "$2" -- "$probe/$3" 2> /dev/null; }

# A backslash before a letter or 0, other than \b \B \s \S \w \W, is a PCRE-style
# escape (\d, \x41, \Q, \p{L}) that extended regex silently misreads; \` and \' are
# GNU-only buffer anchors.
UNSUPPORTED_ESCAPE='(^|[^\])(\\\\)*\\[AC-RT-VX-Zac-rt-vx-z0`'"'"']'

# GNU regex (Linux) reads \b \B \< \> \w \W \s \S as word and space escapes. The
# macOS regex library behind git grep reads most of them as plain letters, so a
# pattern such as \bname\b silently stops matching. There, deny patterns are
# rewritten (see portable) before they are validated and used.
if deny_probe -q '^\<\w\b\s\S\>$' text; then GNU_ESCAPES=1; else GNU_ESCAPES=0; fi

# portable <pattern>: print the pattern for a git grep without GNU escapes, one line
# per variant. \w \W \s \S become POSIX classes and \< \> become [[:<:]] [[:>:]].
# A \b next to a literal word character becomes the one it can be; any other \b
# doubles the variants, one with a word start and one with a word end, which
# together match exactly what \b matches (the macOS engine mishandles an
# alternation of the two). Bracket expressions are copied unchanged. Returns 1 for
# what has no exact rewrite: \B, a back-reference, {,n}, a word boundary inside a
# group followed by * + ? or {}, or more than 64 variants.
portable() {
  local p="$1" i=0 c next add v
  local -a out=("") next_out groups=()
  while (( i < ${#p} )); do
    c="${p:i:1}"
    add="$c"
    if [[ "$c" == "\\" ]]; then
      next="${p:i+1:1}"
      i=$((i + 1))
      case "$next" in
        w) add='[[:alnum:]_]' ;;
        W) add='[^[:alnum:]_]' ;;
        s) add='[[:space:]]' ;;
        S) add='[^[:space:]]' ;;
        '<'|'>'|b)
          for v in "${!groups[@]}"; do groups[v]=1; done
          if [[ "$next" == '<' ]]; then
            add='[[:<:]]'
          elif [[ "$next" == '>' ]]; then
            add='[[:>:]]'
          elif (( i >= 2 )) && [[ "${p:i-2:1}" == [[:alnum:]_] ]] && { (( i == 2 )) || [[ "${p:i-3:1}" != "\\" ]]; }; then
            add='[[:>:]]'
          elif [[ "${p:i+1:1}" == [[:alnum:]_] && "${p:i+2:1}" != [*?\{] ]]; then
            add='[[:<:]]'
          else
            next_out=()
            for v in "${out[@]}"; do next_out+=("${v}[[:<:]]" "${v}[[:>:]]"); done
            out=("${next_out[@]}")
            (( ${#out[@]} > 64 )) && return 1
            add=""
          fi ;;
        B|[1-9]) return 1 ;;
        *) add="\\$next" ;;
      esac
    elif [[ "$c" == '[' ]]; then
      # Copy through the closing ], allowing a leading ^ and ] and [:class:] items.
      local j=$((i + 1))
      [[ "${p:j:1}" == '^' ]] && j=$((j + 1))
      [[ "${p:j:1}" == ']' ]] && j=$((j + 1))
      while (( j < ${#p} )) && [[ "${p:j:1}" != ']' ]]; do
        if [[ "${p:j:2}" == '[:' || "${p:j:2}" == '[=' || "${p:j:2}" == '[.' ]]; then
          local close="${p:j+1:1}]" rest="${p:j+2}"
          [[ "$rest" == *"$close"* ]] || break
          rest="${rest%%"$close"*}"
          j=$((j + 2 + ${#rest} + 2))
        else
          j=$((j + 1))
        fi
      done
      add="${p:i:j-i+1}"
      i=$j
    elif [[ "$c" == '{' && "${p:i+1:1}" == ',' ]]; then
      return 1
    elif [[ "$c" == '(' ]]; then
      groups+=(0)
    elif [[ "$c" == ')' ]] && (( ${#groups[@]} )); then
      [[ "${groups[${#groups[@]}-1]}" == 1 && "${p:i+1:1}" == [*+?\{] ]] && return 1
      unset "groups[${#groups[@]}-1]"
    fi
    for v in "${!out[@]}"; do out[v]="${out[v]}$add"; done
    i=$((i + 1))
  done
  printf '%s\n' "${out[@]}"
}

# valid_regexes <file> <source> <probe> [dest]: every pattern line must compile with
# its engine and must not match the empty string. Deny patterns are written to dest
# in the form the scan uses. Errors name the source and line only.
valid_regexes() {
  local file="$1" source="$2" probe_with="$3" dest="${4:-/dev/null}" n=0 line status variant
  local -a variants
  while IFS= read -r line || [[ -n "$line" ]]; do
    n=$((n + 1))
    line="${line//$'\r'/}"
    [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
    if [[ "$line" =~ $UNSUPPORTED_ESCAPE ]]; then
      echo "error: $source pattern line $n uses an escape extended regex does not support" >&2
      return 1
    fi
    variants=("$line")
    if [[ "$probe_with" == deny_probe && "$GNU_ESCAPES" == 0 ]]; then
      if ! variant="$(portable "$line")"; then
        echo "error: $source pattern line $n uses a construct git grep on this system cannot run exactly" >&2
        return 1
      fi
      variants=()
      while IFS= read -r variant; do variants+=("$variant"); done <<< "$variant"
    fi
    for variant in "${variants[@]}"; do
      "$probe_with" -q "$variant" empty
      status=$?
      if (( status > 1 )); then
        echo "error: $source pattern line $n is not a valid regex" >&2
        return 1
      fi
      if (( status == 0 )); then
        echo "error: $source pattern line $n matches the empty string" >&2
        return 1
      fi
      # Zero-width patterns (\b, ^, $) match inside real text but report nothing.
      if [[ -z "$("$probe_with" -o "$variant" text)" ]] && "$probe_with" -q "$variant" text; then
        echo "error: $source pattern line $n is zero-width" >&2
        return 1
      fi
      printf '%s\n' "$variant" >> "$dest"
    done
  done < "$file"
}

if [[ ! -f "$DENY" ]]; then
  echo "error: $DENY is required" >&2
  exit 2
fi
[[ -f "$DENY.local" ]] && cat "$DENY.local" > "$local_raw"
[[ -n "${PRIVACY_DENYLIST_EXTRA:-}" ]] && printf '%s\n' "$PRIVACY_DENYLIST_EXTRA" > "$extra_raw"
lines "$DENY" | strip > "$tracked"
{ lines "$local_raw"; lines "$extra_raw"; } | strip > "$extra"
[[ -f "$ALLOW" ]] && lines "$ALLOW" | strip > "$allow_patterns"

if [[ ! -s "$tracked" ]]; then
  echo "error: $DENY has no patterns" >&2
  exit 2
fi
valid_regexes "$DENY" "tracked" deny_probe "$patterns" || exit 2
valid_regexes "$local_raw" "local" deny_probe "$patterns" || exit 2
valid_regexes "$extra_raw" "extra" deny_probe "$patterns" || exit 2
[[ -f "$ALLOW" ]] && { valid_regexes "$ALLOW" "allowlist" allow_probe || exit 2; }
if [[ -s "$allow_patterns" ]] && [[ -z "$(printf '%s\n' 'zz/canary.md:1:canary.ts''.net' | grep -avEf "$allow_patterns")" ]]; then
  echo "error: allowlist is too broad; it would hide an obvious match" >&2
  exit 2
fi

# -a scans binary files as text; -o reports each matched token on its own line.
git grep -naoiE -f "$patterns" -- . ":(exclude)$DENY" ":(exclude)$ALLOW" ":(exclude)$SELF" > "$hits" 2> /dev/null
status=$?
if (( status > 1 )); then
  echo "error: git grep failed" >&2
  exit 2
fi

if [[ -s "$allow_patterns" ]]; then
  grep -avEf "$allow_patterns" "$hits" > "$kept"
  status=$?
  if (( status > 1 )); then
    echo "error: allowlist filtering failed" >&2
    exit 2
  fi
  mv "$kept" "$hits"
fi

if [[ -s "$hits" ]]; then
  echo "FAIL privacy denylist: $(wc -l < "$hits" | tr -d ' ') match(es); content withheld"
  cut -d: -f1,2 "$hits" | sort -u | sed 's/^/  /'
  exit 1
fi

extra_count="$(wc -l < "$extra" | tr -d ' ')"
if [[ "${CI:-}" == "true" && "$extra_count" == "0" ]]; then
  echo "::warning title=Privacy guard::No private patterns loaded; only the tracked structural patterns were checked."
fi
echo "OK    privacy denylist: no matches ($(wc -l < "$tracked" | tr -d ' ') tracked + $extra_count private patterns)"
