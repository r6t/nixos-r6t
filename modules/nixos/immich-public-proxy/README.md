# Immich public sharing

The core module runs native IPP, a loopback origin-token gateway, and a private
share-only Immich API listener. It uses explicit peer address sets and a trusted
interface; no overlay daemon or provider identity is required.

```nix
{
  mine.immich-public-proxy = {
    enable = true;
    publicUrl = "https://photos.example.com";
    immichUrl = "http://photo-backend:2284";
    originSecretFile = "/etc/photo-sharing/origin-secrets";
    networkInterface = "wg0";
    backendAddresses = [ "10.50.0.2" ];
  };
}
```

On the backend, enable `backend.enable` and supply `backend.allowedAddresses`.
Empty address sets deny peer access. The core service UID cannot initiate
connections outside its backend set/port and local DNS. `backendPort` must match
the port in `immichUrl`. The publisher must supply `X-Origin-Verify` over HTTPS.

## Today's Tailscale adapter

Set `tailscale.enable = true` on both hosts instead of static address lists. The
adapter maintains authenticated peer sets, adds credential isolation, and runs
foreground Funnel on the proxy. Configure the Tailscale daemon/enrollment
separately. `tailscale.funnel.enable = false` retains discovery without publishing.

The adapter defaults to backend peer `immich` and proxy peer/tag
`immich-public-proxy` / `tag:immich-public-proxy`. Keep the public guest's enrollment
credential scoped to that identity. Tailscale status parsing, naming, and address
ranges live under `tailscale/`; the application and nftables policy stay separate.

The gateway and publisher require `ingressEnableFile`. Removing the marker must
be accompanied by stopping both active services. Runtime origin tokens are one
or two lowercase 64-hex values, one per line; two allow rolling rotation.
Share-dependent responses must remain uncached at the publisher and browser.

## Checks

```fish
python3 -B -m unittest discover -s modules/nixos/immich-public-proxy -p 'test_*.py'
node --test pkgs/immich-public-proxy/redact.test.cjs
```

Set `NIXPKGS_PATH` and `NGINX_BINARY` for rootless core-service integration tests;
set `NFT_BINARY` to check the rendered firewall in a temporary namespace. The
static-peer tests run with Tailscale disabled. Private image tests additionally
evaluate the selected Tailscale adapter and full system derivations.
