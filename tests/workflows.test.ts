/**
 * `tests/package.test.ts` skips its built-files check when `dist/` is missing, so
 * every workflow job that runs the tests must build first. The publish and CI
 * quality jobs must also run `pnpm test:package` on the built package. CI and publish
 * use only GitHub's `actions/*` actions, each pinned to a commit SHA.
 */
import { readdirSync, readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const workflowsDirectory = join(
  dirname(fileURLToPath(import.meta.url)),
  "..",
  ".github",
  "workflows",
);

/** Ordered `pnpm build` / `pnpm test` / `pnpm test:package` steps of each job, by job name. */
function stepsByJob(yaml: string): Map<string, string[]> {
  const jobs = new Map<string, string[]>();
  let inJobs = false;
  let job: string[] | undefined;
  yaml.split("\n").forEach((line) => {
    if (/^\S/.test(line)) {
      inJobs = line.startsWith("jobs:");
      job = undefined;
      return;
    }
    const jobName = /^ {2}([\w-]+):\s*$/.exec(line)?.[1];
    if (inJobs && jobName) {
      job = [];
      jobs.set(jobName, job);
      return;
    }
    const step =
      /^\s*-?\s*run:\s*pnpm (?:run )?(build|test(?::package)?)(?::coverage)?(?=\s|$)/.exec(
        line,
      )?.[1];
    if (job && step) {
      job.push(step);
    }
  });
  return jobs;
}

const workflows = readdirSync(workflowsDirectory).filter((file) =>
  /\.ya?ml$/.test(file),
);

describe("workflows", () => {
  it("finds the publish and CI test steps", () => {
    const publish = stepsByJob(
      readFileSync(join(workflowsDirectory, "publish.yml"), "utf8"),
    );
    const ci = stepsByJob(
      readFileSync(join(workflowsDirectory, "ci.yml"), "utf8"),
    );
    expect(publish.get("quality")).toContain("test");
    expect(ci.get("quality")).toContain("test");
  });

  it.each(["publish.yml", "ci.yml"])(
    "%s runs pnpm test:package after pnpm build in its quality job",
    (file) => {
      const steps =
        stepsByJob(readFileSync(join(workflowsDirectory, file), "utf8")).get(
          "quality",
        ) ?? [];
      const build = steps.indexOf("build");
      const testPackage = steps.indexOf("test:package");
      expect(
        testPackage,
        `${file} quality job has no pnpm test:package step`,
      ).not.toBe(-1);
      expect(build, `${file} quality job has no pnpm build step`).not.toBe(-1);
      expect(
        testPackage > build,
        `${file} runs pnpm test:package before pnpm build`,
      ).toBe(true);
    },
  );

  it.each(["publish.yml", "ci.yml"])(
    "%s uses only GitHub's actions/* actions, pinned to a commit SHA with its version",
    (file) => {
      const uses = readFileSync(join(workflowsDirectory, file), "utf8")
        .split("\n")
        .filter((line) => /^\s*-?\s*uses:/.test(line))
        .map((line) => line.trim());
      expect(uses.length).toBeGreaterThan(0);
      uses.forEach((line) => {
        expect(line, `${file}: pin to actions/<name>@<sha> # vX.Y.Z`).toMatch(
          /^-?\s*uses: actions\/[\w.-]+@[0-9a-f]{40} # v\d+\.\d+\.\d+$/,
        );
      });
    },
  );

  it.each(workflows)("%s builds before it runs the tests", (file) => {
    const jobs = stepsByJob(
      readFileSync(join(workflowsDirectory, file), "utf8"),
    );
    jobs.forEach((steps, name) => {
      const test = steps.indexOf("test");
      if (test === -1) return;
      const build = steps.indexOf("build");
      expect(
        build !== -1 && build < test,
        `job "${name}" in ${file} runs pnpm test before pnpm build`,
      ).toBe(true);
    });
  });
});
