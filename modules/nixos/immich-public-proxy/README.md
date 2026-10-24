# Isolated Immich public sharing

`mine.immich-public-proxy` provides a native IPP v4 service behind a loopback-only
authenticated nginx gateway and a systemd-managed, foreground Tailscale Funnel.
`mine.immich-public-proxy.backend` provides the matching private share-only API
gateway on the Immich host. Neither role needs an Immich API key.

Example origin guest:

```nix
{
  mine.immich-public-proxy = {
    enable = true;
    publicUrl = "https://photos.example.com";
    originSecretFile = "/etc/photo-sharing/origin-secrets";
    funnelEnableFile = "/etc/photo-sharing/enable-funnel";
    backendPeer = "immich";
  };
}
```

Configure Tailscale separately, with a dedicated tagged identity and durable
state. Runtime origin tokens are one or two 64-character lowercase hexadecimal
values, one per line. Two values allow rotation while CloudFront deploys a new
origin header. Both the gateway and Funnel start only while the enable marker
exists. Stop both services when removing that marker from an active guest.

The backend role defaults to port 2284 and accepts only canonical
`immich-public-proxy` with `tag:immich-public-proxy`. It serves only the API reads
and shared-link password login used by the pinned viewer. The existing full
Immich port remains independently protected. Peer address sets refresh atomically
every five seconds and start empty. Names are matched against the local tailnet
suffix, never against a user-editable display name or a suffixed registration.

Both roles require nftables with table-scoped reloads. The proxy service UID is
allowed only local DNS and the private backend peer/port; listeners are denied
on non-loopback interfaces even when `tailscale0` is otherwise trusted. The
backend strips privileged authentication and HTTP method-override headers.

The package is pinned in `pkgs/immich-public-proxy/package.nix`. Its wrapper binds
IPP to IPv4 loopback and redacts credentials from upstream diagnostics. The
upload workspace is not installed. Configuration defaults disable slug links,
uploads, page caching, and full-resolution image delivery. Image downloads
follow the Immich share's permission at preview quality; `settings` can adjust
upstream display/download preferences.

The origin must be accessed over HTTPS by a CDN that inserts `X-Origin-Verify`.
Disable CDN caching and override browser cache headers for all share-dependent
responses. Origin authentication does not replace Immich's per-share checks.

## Verification

```fish
python3 -B -m unittest discover -s modules/nixos/immich-public-proxy -p 'test_*.py'
node --test pkgs/immich-public-proxy/redact.test.cjs
```

Set `NIXPKGS_PATH` to an already-fetched nixpkgs source and `NGINX_BINARY` to an
installed nginx to enable rootless integration tests. These evaluate the real
Nix module and exercise token rotation, method restrictions, uncached partial
responses, secure cookies, and backend authentication filtering, using only
temporary files and loopback sockets. They build no Nix derivations. The
`immich-sharing-tests` flake check runs the pure security and redaction checks.
