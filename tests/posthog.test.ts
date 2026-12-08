import { describe, expect, it, vi } from "vitest";

import { createPostHogOutput } from "../src/posthog.js";

describe("createPostHogOutput", () => {
  it("calls capture with event and properties (AC-4)", () => {
    const capture = vi.fn();
    const output = createPostHogOutput(capture);

    output({
      event: "auth.login",
      level: "info",
      timestamp: "2026-01-01T00:00:00Z",
      userId: "123",
    });

    expect(capture).toHaveBeenCalledOnce();
    expect(capture).toHaveBeenCalledWith("auth.login", {
      level: "info",
      timestamp: "2026-01-01T00:00:00Z",
      userId: "123",
    });
  });

  it("leaves out a toJSON function from the log data", () => {
    const capture = vi.fn();
    const output = createPostHogOutput(capture);

    output({
      event: "user.loaded",
      level: "info",
      timestamp: "2026-01-01T00:00:00Z",
      toJSON: () => "replaced",
      userId: "u1",
    });

    const properties = capture.mock.calls[0]?.[1] as Record<string, unknown>;
    expect(properties).not.toHaveProperty("toJSON");
    expect(JSON.parse(JSON.stringify(properties))).toEqual({
      level: "info",
      timestamp: "2026-01-01T00:00:00Z",
      userId: "u1",
    });
  });

  it("keeps a toJSON data field that is not a function", () => {
    const capture = vi.fn();
    createPostHogOutput(capture)({
      event: "plain",
      level: "info",
      timestamp: "2026-01-01T00:00:00Z",
      toJSON: "kept",
    });

    expect(capture).toHaveBeenCalledWith("plain", {
      level: "info",
      timestamp: "2026-01-01T00:00:00Z",
      toJSON: "kept",
    });
  });

  it("swallows capture errors (AC-E2)", () => {
    const capture = vi.fn().mockImplementation(() => {
      throw new Error("PostHog SDK error");
    });
    const output = createPostHogOutput(capture);

    expect(() => {
      output({
        event: "test",
        level: "info",
        timestamp: "2026-01-01T00:00:00Z",
      });
    }).not.toThrow();
  });

  it("handles rejected promises returned by capture", async () => {
    const rejected = Promise.reject(new Error("network"));
    const catchSpy = vi.spyOn(rejected, "catch");
    const output = createPostHogOutput(() => rejected);

    expect(() => {
      output({
        event: "test",
        level: "info",
        timestamp: "2026-01-01T00:00:00Z",
      });
    }).not.toThrow();

    expect(catchSpy).toHaveBeenCalledOnce();
    await expect(rejected).rejects.toThrow("network");
  });

  it("swallows a non-native thenable that rejects", async () => {
    const unhandled = vi.fn();
    process.on("unhandledRejection", unhandled);
    const then = vi.fn((_: unknown, reject: (reason: unknown) => void) => {
      reject(new Error("network"));
    });
    // eslint-disable-next-line unicorn/no-thenable -- the test checks that a non-native thenable capture result is handled
    const output = createPostHogOutput(() => ({ then }));

    try {
      output({
        event: "test",
        level: "info",
        timestamp: "2026-01-01T00:00:00Z",
      });
      await new Promise((resolve) => setTimeout(resolve, 0));
    } finally {
      process.off("unhandledRejection", unhandled);
    }

    expect(then).toHaveBeenCalledOnce();
    expect(unhandled).not.toHaveBeenCalled();
  });

  it("does not mutate the entry", () => {
    const entry = {
      event: "test",
      level: "info" as const,
      timestamp: "2026-01-01T00:00:00Z",
      userId: "123",
    };
    const capture = vi.fn();

    createPostHogOutput(capture)(entry);

    expect(entry).toEqual({
      event: "test",
      level: "info",
      timestamp: "2026-01-01T00:00:00Z",
      userId: "123",
    });
    expect(capture.mock.calls[0]?.[1]).not.toBe(entry);
  });

  it("ignores a capture result whose then getter throws", () => {
    const output = createPostHogOutput(() => ({
      // eslint-disable-next-line unicorn/no-thenable -- the test checks a capture result whose then getter throws
      get then(): never {
        throw new Error("getter");
      },
    }));

    expect(() => {
      output({
        event: "test",
        level: "info",
        timestamp: "2026-01-01T00:00:00Z",
      });
    }).not.toThrow();
  });
});
