{
  flake.modules.nixos.infra-networkd-journal = { lib, ... }: {
    services.journald.settings.Journal.SystemMaxUse = lib.mkDefault "500M";
    systemd.services.systemd-networkd-wait-online.enable = lib.mkForce false;
  };
}
