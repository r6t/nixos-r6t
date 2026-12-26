# nixos-r6t

Public reusable NixOS/Home Manager module flake. Real hosts, hardware inventory,
Incus images, LAN/storage facts, and runbooks live in `nixos-r6t-private`, a
sibling checkout under `~/git/nixos/` that consumes this repo through
`nixos-r6t.url = "git+file:///home/replace-me/git/nixos/nixos-r6t"`.

Public contract: `modules.nixos.*`, `homeManagerModules.*`,
`nixosModules.default` (legacy wrapper), `checks.*`, `devShells.*`,
`packages.*`, `lib.mkNixosHost`. This repo intentionally exports no concrete
`nixosConfigurations`.

## GitHub SSH Key Input

The non-flake `ssh-keys` input pins the content returned by
`https://github.com/r6t.keys`. Adding, removing, or rotating a GitHub SSH key
changes that content and fails Nix evaluation with an `ssh-keys` `narHash`
mismatch until the lock entry is refreshed:

```fish
nix flake update ssh-keys
```

Run the targeted update from this repository, review the `flake.lock` diff, and
deploy consumers so their authorized keys follow the new pin. This is expected
maintenance for the mutable GitHub keys endpoint, not a direnv cache failure.

References: `docs/DENDRITIC.md` (output/module structure),
`docs/PRIVATE-FLAKE.md` (private wrapper boundary), `docs/NIXVIM.md`
(editor/OpenCode), `docs/THEMING.md` (palette contract),
`docs/NETWORK-ACCOUNTING.md` (accounting model), `devshells.nix`.
