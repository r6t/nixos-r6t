# Dendritic Flake Structure

This flake registers outputs through small colocated `flake-module.nix` files.
Real host/container inventory stays private.

Stable public outputs:

- `modules.nixos.*`: primary NixOS module/profile API.
- `homeManagerModules.*`: portable Home Manager modules.
- `nixosModules.default`: legacy compatibility wrapper.
- `checks.x86_64-linux.pre-commit-check`.
- `lib.mkNixosHost`.

Discovery:

- `flake/modules.nix` finds `modules/home/*/flake-module.nix`.
- `flake/modules.nix` finds `modules/profiles/*/flake-module.nix`.
- `flake/packages.nix` finds `pkgs/*/flake-module.nix`.

Profile rules:

- Profiles model reusable behavior, not one-off host facts.
- Hostnames, hardware imports, mounts, SOPS paths, interface names, NFS mounts,
  Incus profile paths, and measured GPU/LLM tuning belong in private hosts.
- Concrete `nixosConfigurations.<host>` belong in the private wrapper.

Leaf module shape:

- `options.nix`: reusable option declarations.
- `config.nix`: implementation.
- `default.nix`: legacy enable-option wrapper when compatibility is needed.

Prefer direct-importing `options.nix` plus `config.nix` from profiles/hosts. Avoid
new `mine.*.enable` activation hooks for repo-owned composition.

Validation for structure changes:

```fish
./format.fish
git diff --check
nix eval --json .#modules.nixos --apply builtins.attrNames
nix eval --json .#homeManagerModules --apply builtins.attrNames
```

Agents must not build or activate systems.
