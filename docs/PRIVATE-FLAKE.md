# Private Wrapper Flake

`nixos-r6t` is the public reusable layer. A private wrapper flake owns real
hosts, hardware inventory, LAN/storage topology, Incus runtime state, and
runbooks.

Keep public:

- reusable NixOS/Home Manager modules
- reusable profiles under `modules/profiles/`
- generic packages, devshells, checks, and shared helpers
- upstream and eventually-online flake dependencies

Keep private:

- `hosts/`, containers, runtime profiles, seed files, and runbooks
- MACs, PCI/USB IDs, static leases, hostnames, storage UUIDs, and local paths
- SOPS/default secret paths and local agent instructions

Local wrapper input:

```nix
nixos-r6t.url = "path:/home/replace-me/git/nixos/nixos-r6t";
```

Nix locks `path:` inputs by content hash. For local iteration, refresh only the
private wrapper's local public-flake input before rebuild:

```fish
nix flake update --flake ~/git/nixos/nixos-r6t-private nixos-r6t
nixos-rebuild switch --flake ~/git/nixos/nixos-r6t-private#(hostname)
```

That updates the locked local `nixos-r6t` snapshot. Upstream pins still move only
when `nixos-r6t/flake.lock` is updated separately.

The private wrapper must not add a direct upstream input. `nixos-r6t` owns and
re-exports those modules, packages, and integration files. Refresh upstream
inputs in the public flake first, then refresh the private wrapper's
`nixos-r6t` path input.

Use public profiles from `inputs.nixos-r6t.modules.nixos.*`, then add private
host files such as `./hosts/<host>/configuration.nix`.

Concrete `nixosConfigurations.<host>` belong in the private wrapper. Public-layer
changes and private host-composition changes are reviewed in their own repos.
