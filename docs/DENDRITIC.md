# Dendritic Flake Structure

Outputs register through small colocated `flake-module.nix` files. Real
host/container inventory stays private.

Stable public outputs: `modules.nixos.*` (primary NixOS module/profile API),
`homeManagerModules.*`, `nixosModules.default` (legacy wrapper),
`checks.x86_64-linux.pre-commit-check`, `lib.mkNixosHost`.

Discovery: `flake/modules.nix` finds `modules/{home,profiles}/*/flake-module.nix`;
`flake/packages.nix` finds `pkgs/*/flake-module.nix`.

Rules:

- Profiles model reusable behavior; hostnames, hardware, mounts, SOPS paths,
  interface names, NFS mounts, Incus profile paths, and measured GPU/LLM tuning
  belong in private hosts, and concrete `nixosConfigurations.<host>` in the
  private wrapper.
- Leaf modules: `options.nix` (declarations), `config.nix` (implementation),
  `default.nix` (legacy enable wrapper). Prefer direct-importing options +
  config over new `mine.*.enable` hooks for repo-owned composition.

Validation for structure changes:

```fish
./format.fish
git diff --check
nix eval --json .#modules.nixos --apply builtins.attrNames
nix eval --json .#homeManagerModules --apply builtins.attrNames
```
