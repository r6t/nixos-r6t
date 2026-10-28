{ inputs, ... }:

{
  perSystem = { pkgs, ... }: {
    packages.mcp-nixos = inputs.mcp-nixos.lib.mkMcpNixos {
      inherit pkgs;
      python3Packages = pkgs.python3Packages.overrideScope (_final: prev: {
        # Upstream checks mcp-types.version while choosing mcp; keep that
        # metadata tied to the previous mcp instead of the package-set fixpoint.
        mcp-types = prev.mcp-types.override { inherit (prev) mcp; };
      });
    };
  };
}
