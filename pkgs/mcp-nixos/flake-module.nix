{ inputs, ... }:

{
  perSystem = { system, ... }: {
    packages.mcp-nixos = inputs.mcp-nixos.packages.${system}.mcp-nixos;
  };
}
