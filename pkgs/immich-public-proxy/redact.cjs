// Upstream diagnostics include bearer share keys and upstream URLs. Sanitize
// every console sink, including exceptions, before journald receives the data.
const { format } = require("node:util");

function redact(message) {
  return message
    .replace(
      /\b(password|authorization|cookie|secret)\b["']?\s*[:=]\s*(?:"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|[^\s,;}]+)/gi,
      "$1: [redacted]",
    )
    .replace(/https?:\/\/[^\s"'<>]+/gi, "[url]")
    .replace(/\/(?:share|s)\/[^\s"'<>]*/g, "/[share]")
    .replace(/\b[A-Za-z0-9_-]{40,}\b/g, "[redacted]")
    .replace(/((?:link|key|slug)\s+)[^\s,;]+/gi, "$1[redacted]");
}

for (const level of ["log", "info", "warn", "error", "debug", "trace"]) {
  const write = console[level].bind(console);
  console[level] = (...args) => write(redact(format(...args)));
}

module.exports = { redact };
