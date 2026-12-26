{ pkgs, ... }:

{
  # Thin wrapper: uid 1000/gid 100 (users) matches bind-mounted data ownership,
  # plus LAN firewall ports. Paths, transcoding, and hardwareAcceleration are
  # set by the consuming host/container via services.jellyfin.*.
  users.users.jellyfin = {
    uid = 1000;
    group = "users";
    isSystemUser = true;
    home = "/var/lib/jellyfin";
  };

  services.jellyfin = {
    enable = true;
    user = "jellyfin";
    group = "users";
    openFirewall = true;
  };

  environment.systemPackages = [
    pkgs.jellyfin
    pkgs.jellyfin-web
    pkgs.jellyfin-ffmpeg
  ];
}
