{ inputs, ... }:

{
  flake = {
    modules.nixos.letterscope = inputs.letterscope.nixosModules.letterscope;
    hermesIntegrations.letterscope = inputs.letterscope.hermesIntegrations;
  };
}
