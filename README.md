# nixos-r6t

Public reusable NixOS/Home Manager module flake. Real hosts, hardware inventory,
Incus images, LAN/storage facts, and operational runbooks live in
`nixos-r6t-private`.

Public contract:

- `modules.nixos.*`: primary NixOS module/profile API.
- `homeManagerModules.*`: portable Home Manager modules.
- `nixosModules.default`: legacy compatibility wrapper.
- `checks.*`, `devShells.*`, `packages.*`, and `lib.mkNixosHost`.
- `hermesIntegrations.letterscope`: LetterScope's reusable Hermes plugin and
  skill.

This repo intentionally exports no concrete `nixosConfigurations`.

Local workspace shape:

```text
~/git/nixos/nixos-r6t
~/git/nixos/nixos-r6t-private
```

The private flake consumes this repo through:

```nix
nixos-r6t.url = "git+file:///home/replace-me/git/nixos/nixos-r6t";
```

## GitHub SSH Key Input

The non-flake `ssh-keys` input pins the content returned by
`https://github.com/r6t.keys`. Adding, removing, or rotating a GitHub SSH key
changes that content and causes Nix evaluation to fail with an `ssh-keys`
`narHash` mismatch until the lock entry is refreshed:

```fish
nix flake update ssh-keys
```

Run the targeted update from this repository, review the `flake.lock` diff, and
deploy consumers so their authorized keys follow the new pin. This is expected
maintenance for the mutable GitHub keys endpoint, not a direnv cache failure.

Useful references:

- `docs/DENDRITIC.md`: output/module structure.
- `docs/PRIVATE-FLAKE.md`: private wrapper boundary.
- `devshells.nix`: shared devshell definitions.
