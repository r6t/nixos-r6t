# Private Wrapper Flake

This public repo is the reusable module/profile layer. A separate private flake
owns real hosts, hardware inventory, LAN/storage topology, Incus runtime state,
and private runbooks.

## Boundary

Keep private:

- `hosts/`
- Incus image definitions, runtime profiles, and seed files
- host-specific scripts and troubleshooting runbooks
- real MACs, PCI/USB IDs, static leases, LAN IPs, hostnames, storage UUIDs, and
  local paths
- local agent instructions that mention private infrastructure

Keep public:

- reusable NixOS/Home Manager modules
- reusable profiles under `modules/profiles/`
- generic packages under `pkgs/`
- devshells and formatting/check wiring

## Wrapper Shape

A private flake should import this repo and instantiate real hosts there. In a
single-user deployment where Gitea is primary, the private flake can lock the
public layer from the Gitea repository and use local `--override-input` only for
temporary same-checkout testing.

```nix
{
  inputs = {
    nixos-r6t.url = "git+ssh://git@example.invalid/owner/nixos-r6t.git";

    nixpkgs.follows = "nixos-r6t/nixpkgs";
    flake-parts.follows = "nixos-r6t/flake-parts";
    home-manager.follows = "nixos-r6t/home-manager";
    hardware.follows = "nixos-r6t/hardware";
    nix-flatpak.follows = "nixos-r6t/nix-flatpak";
    nixvim.follows = "nixos-r6t/nixvim";
    plasma-manager.follows = "nixos-r6t/plasma-manager";
    pre-commit-hooks.follows = "nixos-r6t/pre-commit-hooks";
    sops-nix.follows = "nixos-r6t/sops-nix";
  };

  outputs = inputs@{ flake-parts, ... }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      systems = [ "x86_64-linux" ];

      flake.nixosConfigurations.example-host = inputs.nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        specialArgs = {
          inherit inputs;
          userConfig = {
            username = "replace-me";
            homeDirectory = "/home/replace-me";
          };
          isNixOS = true;
        };
        modules = [
          inputs.nixos-r6t.modules.nixos.r6t-base
          inputs.nixos-r6t.modules.nixos.r6t-home-core
          ./hosts/example-host/configuration.nix
        ];
      };
    };
}
```

The private wrapper can also use the dendritic `flake.modules.nixos.<host>` shape
and a small host-registration helper; the important boundary is that private host
facts stay in the private flake while reusable profile imports come from
`inputs.nixos-r6t.modules.nixos.*`.

## Migration Notes

This public repo ignores private paths so local copies can remain beside the
public module code during migration. Do not rely on ignored files as the only
copy long term; move them into the private flake checkout before cleaning the
workspace.

For local development against an uncommitted public checkout, prefer a temporary
override instead of changing the committed private input:

```fish
nix eval --override-input nixos-r6t git+file:///path/to/nixos-r6t .#nixosConfigurations --apply builtins.attrNames
```
