{ lib, config, pkgs, ... }:

{
  environment.systemPackages = with pkgs; [ asusctl ];
  services.asusd = {
    enable = true;
    auraConfigs = lib.mapAttrs (_: text: { inherit text; }) config.mine.asusctl.auraConfigs;
  };
  # Upstream unit has no [Install] and ships no D-Bus activation file.
  systemd.services.asusd.wantedBy = [ "multi-user.target" ];
  # asusd's ProtectSystem=strict sandbox fails (status=226/NAMESPACE) when
  # /etc/asusd is missing; the NixOS module creates it only when configured.
  systemd.tmpfiles.rules = [ "d /etc/asusd 0755 root root -" ];
}
