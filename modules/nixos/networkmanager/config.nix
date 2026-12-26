{ config, ... }:

{
  networking.networkmanager = {
    enable = true;
    wifi.macAddress = config.mine.networkmanager.wifiMacAddress;
    # stable-ssid: per-SSID stable MAC — the AP never sees MAC churn between
    # association attempts (no Reason 9 deauth), yet MACs differ per SSID.
    # Applies only to NEW connections; fix existing ones with:
    #   nmcli connection modify <name> 802-11-wireless.cloned-mac-address stable-ssid
    wifi.scanRandMacAddress = true; # keep scan-time randomization for privacy
  };
}
