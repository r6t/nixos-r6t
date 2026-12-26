# Security Policy

Public NixOS flake for personal infrastructure. Treat all committed content as
public, reusable reference material.

## Reporting

Report security issues privately — GitHub private vulnerability reporting if
enabled, otherwise a private channel already known to you, with only the minimum
detail needed to establish impact. Never open a public issue with exploit steps,
active secrets, or proof-of-compromise data. Include affected paths, the exposed
asset or trust boundary, reachability (internet, LAN, tailnet, local, container,
build env), and a minimal reproduction.

## Threat model

Not automatically security issues here:

- Public hostnames, domains, local IP addresses, local mount paths.
- Public SSH keys and GitHub public key URLs.
- Placeholder secrets in examples; references to secret paths under
  `/run/secrets`, SOPS-managed locations, or host-local encrypted storage.
- Hardware UUIDs and PCI paths, absent a concrete exploit path.

Security-sensitive; do not commit unless intentional, reviewed, and documented:

- Plaintext secrets, private keys, tokens, cookies, session files, recovery
  codes, seed phrases.
- Password hashes for remotely reachable services.
- Reusable enrollment keys or bootstrap tokens that could let a compromised
  machine join a private network.
- Public reverse-proxy routes to services without auth, rate limits, or an
  explicit public-use threat model.
- Writable host mounts into containers exposing broad source trees, media
  libraries, backups, or application configuration.
- Mutable container images or external artifacts in privileged/public services
  without a pinning and update strategy.

## Review checklist

Before merging infrastructure changes:

- Secrets live outside git or are referenced by path only.
- Public routes require app/route auth, mTLS, IP allowlists, tailnet-only
  access, or an explicit anonymous-safe decision; monitoring, metrics, logs,
  admin UIs, model APIs, and proxy-like tools are never exposed anonymously by
  accident.
- Firewalls allow the minimum ports per interface; broad trusted interfaces only
  when the upstream ACL boundary is intentionally relied upon.
- Containers bind host proxy devices to `127.0.0.1` when only the host reverse
  proxy needs access; mounts are read-only and scoped to the smallest practical
  path unless writes are required.
- Nesting, GPU passthrough, host networking, Docker-in-LXC, and other isolation
  relaxations only for workloads that need them.
- Enrollment keys are short-lived, tagged, least-privilege, mounted read-only,
  and rotated after suspected exposure.
- NFS, SMB, SSH, Incus, and admin APIs restricted to specific clients or
  management networks.
- Logs get restrictive permissions and safe rotation — they can carry tokens,
  URLs, headers, and personal data.
- External images, package sources, and plugins pinned or reviewed before
  deployment.

## Incident response

Exposed credential or secret:

- Revoke/rotate first — removing it from git is not sufficient.
- Audit live systems and logs for use of the old credential during the exposure
  window; replace shared credentials with per-service/per-host ones; document
  root cause and the prevention added.

Unintentionally exposed public service:

- Remove the route or restrict access first; check service, reverse-proxy logs,
  and application state for abuse; rotate credentials that may appear in logs;
  add a regression check so the pattern is not repeated.

Security review is normal maintenance: periodically audit public routes, tailnet
ACL assumptions, container mounts, service authentication, and secret references.
