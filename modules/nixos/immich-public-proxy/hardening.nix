{
  NoNewPrivileges = true;
  CapabilityBoundingSet = "";
  ProtectSystem = "strict";
  ProtectHome = true;
  ProtectProc = "invisible";
  PrivateTmp = true;
  PrivateDevices = true;
  ProtectKernelTunables = true;
  ProtectKernelModules = true;
  ProtectKernelLogs = true;
  ProtectControlGroups = true;
  RestrictSUIDSGID = true;
  RestrictRealtime = true;
  LockPersonality = true;
  UMask = "0077";
  InaccessiblePaths = [
    "-/etc/tailscale"
    "-/var/lib/tailscale"
    "-/run/tailscale"
    "-/run/secrets"
    "-/nix/var/nix/daemon-socket"
    "-/run/dbus"
    "-/run/systemd/private"
  ];
}
