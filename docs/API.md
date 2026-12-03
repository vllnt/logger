# @vllnt/logger API

Reference for every public export. This file ships in the npm package, so the copy at
`node_modules/@vllnt/logger/docs/API.md` matches the installed version. The TypeScript sources
ship in `node_modules/@vllnt/logger/src/`.

## Entry points

The package is ESM only (`import`; there is no `require` condition). Every entry point ships
its own type declarations.

| Import                  | Exports                                                                                                                                                                                                   |
| ----------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `@vllnt/logger`         | `createBackendLogger`, `createLogger`, `createExtendedLogger`, `consoleOutput`, `composeOutputs`, `formatLogEntry`, `parseLogLevel`; types `LogLevel`, `LogData`, `LogEntry`, `LogOutput`, `Logger`, `ExtendedLogger`, `LoggerConfig` |
| `@vllnt/logger/convex`  | `createConvexLogger`                                                                                                                                                                                      |
| `@vllnt/logger/posthog` | `createPostHogOutput`; type `PostHogCapture`                                                                                                                                                              |
| `@vllnt/logger/testing` | `createTestOutput`; type `TestOutput`                                                                                                                                                                     |

Shared types (`LogEntry`, `LogLevel`, …) are exported only from `@vllnt/logger`.

Examples use placeholders (`posthog` for a posthog-js instance, `apiKey`, `distinctId`,
`fetchRows`, `orderId`) and Vitest's `expect`.

## Behaviour shared by every logger

- The emitted `event` is `<scope>.<event>`: `createLogger("auth", …).info("login")` emits
  `auth.login`.
- Levels by severity: `debug` < `info` < `warn` < `error`. An entry is emitted when its level is
  at or above the configured level.
- `getLogLevel` runs on every log call. Its result goes through `parseLogLevel`; an invalid value
  or a throw falls back to `info`.
- Log calls never throw. A throwing `getLogLevel`, output or data getter is swallowed.
- Data is spread first, then `event`, `level` and `timestamp` (ISO 8601), so data cannot
  overwrite those three fields.
- Outputs are synchronous: a returned promise is not awaited. `createPostHogOutput` swallows
  rejections, but a promise rejected by any other output is not handled; in Node.js that is an
  unhandled rejection, so catch inside an async output. There is no built-in redaction.

## `@vllnt/logger`

### `createBackendLogger(scope: string): ExtendedLogger`

Node.js preset. Reads `LOG_LEVEL` from `process.env` on each call, parsed with
`parseLogLevel(value, "warn")`, so the default is `warn`. Without `process` it uses `warn`.
Writes with `consoleOutput`.

```ts
import { createBackendLogger } from "@vllnt/logger";

const logger = createBackendLogger("payments");
logger.warn("charge.declined", { amount: 99 });
// console.warn: {"amount":99,"event":"payments.charge.declined","level":"warn","timestamp":"2026-11-27T12:00:00.000Z"}
```

### `createLogger(scope: string, config: LoggerConfig): Logger`

Core factory with your own level source and output.

```ts
import { consoleOutput, createLogger } from "@vllnt/logger";

const logger = createLogger("api", {
  getLogLevel: () => "debug",
  output: consoleOutput,
});
logger.debug("request", { path: "/health" });
```

### `createExtendedLogger(scope: string, config: LoggerConfig): ExtendedLogger`

`createLogger` plus `withTiming` and `withTimingSync`:

- `withTiming<T>(label: string, execute: () => Promise<T>, extraData?: LogData): Promise<T>`
- `withTimingSync<T>(label: string, execute: () => T, extraData?: LogData): T`

Both log `info` `<scope>.<label>.start` with `extraData`, then `info` `<scope>.<label>.complete`
with `extraData` and `durationMs`. If `execute` throws, they log `error` `<scope>.<label>.error`
with `extraData`, `durationMs` and `error` (the `Error` message; `String(error)`, for example
`"Error: 42"`, when an Error's `message` is not a string; otherwise `String(value)`, or
`"[unprintable error]"`), then rethrow the original error. The message is logged verbatim.
An entry whose `extraData` cannot be read (for example a throwing getter) is dropped; the helpers
still return the result or rethrow the original error. `.complete` and `.error` replace
`extraData.durationMs`, and `.error` also replaces `extraData.error`; `.start` logs `extraData`
unchanged. An `Error` from another realm (for example `node:vm`) counts as an `Error`.

```ts
import { consoleOutput, createExtendedLogger } from "@vllnt/logger";

const logger = createExtendedLogger("db", {
  getLogLevel: () => "info",
  output: consoleOutput,
});
const rows = await logger.withTiming("query", () => fetchRows(), { table: "users" });
// db.query.start, then db.query.complete with durationMs
```

### `consoleOutput(entry: LogEntry): void`

Default output. Writes `JSON.stringify(entry)` to `console.debug`, `console.info`,
`console.warn` or `console.error` by level. `BigInt` is written as a string, an `Error` (also one
from another realm, such as `node:vm`) as its own enumerable fields (such as `code` and `errno`)
plus `name`, `message` and `stack`, skipping a field it cannot read, a circular reference as
`"[Circular]"`. A `toJSON` function at the top level of the data is skipped, so it cannot replace
the line. If serialization still fails (a throwing `toJSON` or getter, or data nested
thousands of levels deep) it writes `[logger:serialize-error] event=<event> level=<level>`,
leaving out a field it cannot read. An unreadable or unknown `level` writes to `console.info`.
A throwing `console` method is swallowed. It never throws.

```ts
import { consoleOutput, formatLogEntry } from "@vllnt/logger";

consoleOutput(formatLogEntry("error", "job.failed", { error: new Error("timeout") }));
```

### `composeOutputs(...outputs: LogOutput[]): LogOutput`

Returns one output that calls each output in order. A throwing output does not stop the next
one. Every output receives the same entry object, so an output must not mutate it.

```ts
import { composeOutputs, consoleOutput } from "@vllnt/logger";
import { createPostHogOutput } from "@vllnt/logger/posthog";

const output = composeOutputs(consoleOutput, createPostHogOutput(posthog.capture.bind(posthog)));
```

### `formatLogEntry(level: LogLevel, event: string, data?: LogData): LogEntry`

Builds an entry: `{ ...data, event, level, timestamp }`. It does not add a scope prefix.

```ts
import { formatLogEntry } from "@vllnt/logger";

formatLogEntry("info", "cache.hit", { key: "user:1" });
// { key: "user:1", event: "cache.hit", level: "info", timestamp: "2026-11-27T12:00:00.000Z" }
```

### `parseLogLevel(value: string | undefined, defaultLevel?: LogLevel): LogLevel`

Trims and lowercases `value`. Returns it when it is `debug`, `info`, `warn` or `error`, otherwise
`defaultLevel` (default `info`).

```ts
import { parseLogLevel } from "@vllnt/logger";

parseLogLevel(" WARN "); // "warn"
parseLogLevel("verbose", "error"); // "error"
```

### Types

```ts
type LogLevel = "debug" | "error" | "info" | "warn";
type LogData = Record<string, unknown>;
type LogEntry = { event: string; level: LogLevel; timestamp: string } & Record<string, unknown>;
type LogOutput = (entry: LogEntry) => void;

type Logger = {
  debug: (event: string, data?: LogData) => void;
  error: (event: string, data?: LogData) => void;
  info: (event: string, data?: LogData) => void;
  warn: (event: string, data?: LogData) => void;
};

type ExtendedLogger = Logger & {
  withTiming: <T>(label: string, execute: () => Promise<T>, extraData?: LogData) => Promise<T>;
  withTimingSync: <T>(label: string, execute: () => T, extraData?: LogData) => T;
};

type LoggerConfig = {
  /** Called on every log call. */
  getLogLevel: () => LogLevel;
  output: LogOutput;
};
```

## `@vllnt/logger/convex`

### `createConvexLogger(scope: string, level?: LogLevel): ExtendedLogger`

Logger for Convex queries, mutations and actions. Uses the fixed `level` (default `info`) and
`consoleOutput`. It does not read `process.env`.

```ts
import { createConvexLogger } from "@vllnt/logger/convex";

const logger = createConvexLogger("orders", "debug");
logger.info("created", { orderId });
```

## `@vllnt/logger/posthog`

### `createPostHogOutput(capture: PostHogCapture): LogOutput`

Calls `capture(entry.event, properties)`, where `properties` is the entry without `event`
(`level`, `timestamp` and your data). A `toJSON` function at the top level of the data is left
out, so it cannot replace the properties when the client serializes them. Errors thrown by
`capture`, and rejections of a promise it returns, are swallowed. No PostHog SDK dependency: pass
your own function. posthog-js `capture(event, properties)` takes the same parameters; the arrow
wrapper keeps its `this` bound:

```ts
import { createLogger } from "@vllnt/logger";
import { createPostHogOutput } from "@vllnt/logger/posthog";

const logger = createLogger("billing", {
  getLogLevel: () => "info",
  output: createPostHogOutput((event, properties) => posthog.capture(event, properties)),
});
```

posthog-node `capture` takes one object, so wrap it. The `= {}` default keeps the wrapper valid
under `exactOptionalPropertyTypes`, where posthog-node's `properties` does not accept `undefined`:

```ts
import { createPostHogOutput } from "@vllnt/logger/posthog";
import { PostHog } from "posthog-node";

const client = new PostHog(apiKey);
const output = createPostHogOutput((event, properties = {}) =>
  client.capture({ distinctId, event, properties }),
);
```

### `PostHogCapture`

```ts
type PostHogCapture = (event: string, properties?: Record<string, unknown>) => unknown;
```

## `@vllnt/logger/testing`

### `createTestOutput(): TestOutput`

An output that stores every entry in `entries`, for assertions.

```ts
import { createLogger } from "@vllnt/logger";
import { createTestOutput } from "@vllnt/logger/testing";

const { entries, output } = createTestOutput();
const logger = createLogger("test", { getLogLevel: () => "debug", output });
logger.info("hello", { a: 1 });
expect(entries[0]).toMatchObject({ event: "test.hello", level: "info", a: 1 });
```

### `TestOutput`

```ts
type TestOutput = {
  entries: readonly LogEntry[];
  output: LogOutput;
};
```
