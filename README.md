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
nixos-r6t.url = "path:/home/replace-me/git/nixos/nixos-r6t";
```

Useful references:

- `docs/DENDRITIC.md`: output/module structure.
- `docs/PRIVATE-FLAKE.md`: private wrapper boundary.
- `devshells.nix`: shared devshell definitions.
