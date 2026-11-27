{ lib, config, pkgs, ... }:

let
  cfg = config.mine.z13;
  perms = cfg.z13ctl.permissions;
  inherit (cfg) tablet;

  tabletPython = pkgs.python3.withPackages (ps: [ ps.evdev ]);

  postureScript = pkgs.writeTextFile {
    name = "z13-posture";
    text = builtins.readFile ./scripts/posture.py;
    executable = true;
    destination = "/bin/z13-posture";
  };

  touchScrollScript = pkgs.writeTextFile {
    name = "z13-touch-scroll";
    text = builtins.readFile ./scripts/touch-scroll.py;
    executable = true;
    destination = "/bin/z13-touch-scroll";
  };
in
{
  environment.systemPackages =
    [ cfg.z13ctl.package ]
    ++ lib.optionals tablet.enable [ pkgs.kdePackages.plasma-keyboard ];

  # Accelerometer access for KScreen auto-rotate (gated on the virtual
  # tablet-mode switch published by z13-posture).
  hardware.sensor.iio.enable = tablet.enable;

  services.udev.extraRules = lib.concatStringsSep "\n" (
    (lib.optional perms.enable ''
      # ASUS ROG Flow Z13 HID devices used by z13ctl for keyboard/lightbar RGB.
      SUBSYSTEM=="hidraw", ATTRS{idVendor}=="0b05", ATTRS{idProduct}=="18c6", MODE="0660", GROUP="${perms.group}"
      SUBSYSTEM=="hidraw", ATTRS{idVendor}=="0b05", ATTRS{idProduct}=="1a30", MODE="0660", GROUP="${perms.group}"

      # z13ctl control surfaces exposed by asus-wmi, asus-armoury, and asus-nb-wmi.
      ACTION=="add", SUBSYSTEM=="platform-profile", RUN+="${pkgs.coreutils}/bin/chgrp ${perms.group} /sys%p/profile", RUN+="${pkgs.coreutils}/bin/chmod g+w /sys%p/profile"
      ACTION=="add", SUBSYSTEM=="platform-profile", KERNELS=="asus-nb-wmi", RUN+="${pkgs.coreutils}/bin/chgrp ${perms.group} /sys/class/power_supply/BAT0/charge_control_end_threshold", RUN+="${pkgs.coreutils}/bin/chmod g+w /sys/class/power_supply/BAT0/charge_control_end_threshold"
      ACTION=="add", SUBSYSTEM=="input", KERNEL=="event*", ATTRS{name}=="Asus WMI hotkeys", MODE="0660", GROUP="${perms.group}"
      ACTION=="add", SUBSYSTEM=="firmware-attributes", KERNEL=="asus-armoury", RUN+="${pkgs.coreutils}/bin/chgrp ${perms.group} /sys/class/firmware-attributes/asus-armoury/attributes/boot_sound/current_value", RUN+="${pkgs.coreutils}/bin/chmod g+w /sys/class/firmware-attributes/asus-armoury/attributes/boot_sound/current_value"
      ACTION=="add", SUBSYSTEM=="firmware-attributes", KERNEL=="asus-armoury", RUN+="${pkgs.coreutils}/bin/chgrp ${perms.group} /sys/class/firmware-attributes/asus-armoury/attributes/panel_overdrive/current_value", RUN+="${pkgs.coreutils}/bin/chmod g+w /sys/class/firmware-attributes/asus-armoury/attributes/panel_overdrive/current_value"
      ACTION=="add", SUBSYSTEM=="hwmon", ATTR{name}=="asus_custom_fan_curve", RUN+="${pkgs.runtimeShell} -c '${pkgs.coreutils}/bin/chgrp ${perms.group} /sys%p/pwm*; ${pkgs.coreutils}/bin/chmod g+w /sys%p/pwm*'"
      ACTION=="add", SUBSYSTEM=="hwmon", ATTR{name}=="asus", RUN+="${pkgs.runtimeShell} -c 'for f in /sys%p/pwm*_enable; do [ -e \"$$f\" ] && ${pkgs.coreutils}/bin/chgrp ${perms.group} \"$$f\" && ${pkgs.coreutils}/bin/chmod g+w \"$$f\"; done'"
      ACTION=="add", SUBSYSTEM=="platform", KERNEL=="asus-nb-wmi", RUN+="${pkgs.runtimeShell} -c 'for f in /sys/devices/platform/asus-nb-wmi/ppt_*; do [ -e \"$$f\" ] && ${pkgs.coreutils}/bin/chgrp ${perms.group} \"$$f\" && ${pkgs.coreutils}/bin/chmod g+w \"$$f\"; done'"
    '')
    ++ (lib.optional tablet.enable ''
      # ELAN9008 touchscreen: raw event read access for z13-touch-scroll.
      ACTION=="add", SUBSYSTEM=="input", ATTRS{name}=="ELAN9008*", TAG+="uaccess"

      # uinput: the virtual tablet-mode switch and touch-action mouse created
      # by the z13-posture and z13-touch-scroll user services.
      KERNEL=="uinput", MODE="0660", GROUP="${perms.group}"
    '')
  );

  systemd.services.z13ctl-perms = lib.mkIf perms.enable {
    description = "z13ctl sysfs permissions";
    after = [ "sysinit.target" ];
    wantedBy = [ "multi-user.target" ];
    path = [ pkgs.coreutils ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      for f in /sys/class/power_supply/BAT*/charge_control_end_threshold; do
        [ -e "$f" ] && chgrp ${perms.group} "$f" && chmod g+w "$f" || true
      done

      for f in \
        /sys/class/firmware-attributes/asus-armoury/attributes/boot_sound/current_value \
        /sys/class/firmware-attributes/asus-armoury/attributes/panel_overdrive/current_value; do
        [ -e "$f" ] && chgrp ${perms.group} "$f" && chmod g+w "$f" || true
      done

      for f in /sys/devices/platform/asus-nb-wmi/ppt_*; do
        [ -e "$f" ] && chgrp ${perms.group} "$f" && chmod g+w "$f" || true
      done

      for f in \
        /sys/kernel/ryzen_smu_drv/smu_args \
        /sys/kernel/ryzen_smu_drv/mp1_smu_cmd \
        /sys/kernel/ryzen_smu_drv/rsmu_cmd; do
        [ -e "$f" ] && chgrp ${perms.group} "$f" && chmod g+w "$f" || true
      done
    '';
  };

  systemd.user.services = lib.mkIf tablet.enable {
    z13-posture = {
      description = "Z13 posture detection and tablet-mode switch";
      wantedBy = [ "graphical-session.target" ];
      after = [ "graphical-session.target" ];
      partOf = [ "graphical-session.target" ];
      path = [ pkgs.kdePackages.libkscreen pkgs.glib pkgs.procps pkgs.bash ];
      serviceConfig = {
        ExecStart = "${tabletPython}/bin/python ${postureScript}/bin/z13-posture --output ${tablet.eDPOutput} --tablet-scale ${tablet.tabletScale} --laptop-scale ${tablet.laptopScale}";
        Restart = "on-failure";
        RestartSec = 5;
      };
    };

    z13-touch-scroll = lib.mkIf tablet.touchScroll {
      description = "Z13 touchscreen two-finger scroll and context menu";
      wantedBy = [ "graphical-session.target" ];
      after = [ "graphical-session.target" ];
      partOf = [ "graphical-session.target" ];
      path = [ pkgs.kdePackages.libkscreen ];
      serviceConfig = {
        ExecStart = "${tabletPython}/bin/python ${touchScrollScript}/bin/z13-touch-scroll";
        Restart = "on-failure";
        RestartSec = 5;
      };
    };
  };

  # Initial rollout is intentionally CLI-only. z13ctl's daemon, z13gui's user
  # service, and z13-fnlockd should be added declaratively here after the CLI is
  # validated on the GZ302. If z13-fnlockd is added, keep asusctl available while
  # its F5 mapping shells out to `asusctl profile next`.
}
