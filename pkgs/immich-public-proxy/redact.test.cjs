const assert = require("node:assert/strict");
const { test } = require("node:test");
const { format } = require("node:util");
const { redact } = require("./redact.cjs");

test("share URLs and bare keys are removed from diagnostics", () => {
  const key = "k".repeat(67);
  for (const message of [
    `Serving link ${key}`,
    `Failed https://private.example/api/shared-links/me?key=${key}`,
    `Invalid route /share/photo/${key}/asset/preview`,
    `Unexpected response: ${key}`,
  ]) {
    assert.ok(!redact(message).includes(key));
  }
});

test("JSON and inspected objects do not disclose password or cookie values", () => {
  const sensitive = {
    password: "small password",
    authorization: "Bearer private",
    cookie: "session=private-value",
    secret: "short-secret",
  };
  for (const message of [JSON.stringify(sensitive), format(sensitive)]) {
    const result = redact(message);
    for (const value of Object.values(sensitive)) {
      assert.ok(!result.includes(value));
    }
  }
});
