{ config, pkgs, ... }:

let
  # ddcci auto-probing is broken on kernel 6.8+: register the device from udev
  ddcci-attach = pkgs.writeShellScript "ddcci-attach" ''
    sleep 2
    echo ddcci 0x37 > "/sys/$1/new_device" 2>/dev/null || true
  '';
in
{
  boot.kernelModules = [ "i2c-dev" "ddcci_backlight" ];
  boot.extraModulePackages = [ config.boot.kernelPackages.ddcci-driver ];
  hardware.i2c.enable = true;
  users.users.r6t.extraGroups = [ "i2c" ];

  environment.systemPackages = [ pkgs.ddcutil ];

  services.udev.extraRules = ''
    KERNEL=="i2c-[0-9]*", GROUP="i2c", MODE="0660", TAG+="uaccess"

    # ddcci auto-probing broken on kernel 6.8+; attach on AMDGPU adapter add
    SUBSYSTEM=="i2c", ATTR{name}=="AMDGPU DM i2c hw bus *", ACTION=="add", RUN+="${ddcci-attach} %S%p"
  '';
}
