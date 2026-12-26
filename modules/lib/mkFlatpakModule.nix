# Generate a flatpak module installing an app behind an enable option.
# Usage: (mkFlatpakModule { name = "zoom"; appId = "us.zoom.Zoom"; })
{ name
, appId ? null
, configModule ? null
, optionsModule ? null
, description ? "enable ${name} via flatpak"
}:

{ lib, config, ... }:
let
  moduleConfig =
    if configModule != null then
      configModule
    else
      {
        services.flatpak.packages = [
          { inherit appId; origin = "flathub"; }
        ];
      };
in
{
  imports = lib.optionals (optionsModule != null) [ optionsModule ];

  options = lib.optionalAttrs (optionsModule == null) {
    mine.flatpak.${name}.enable = lib.mkEnableOption description;
  };

  config = lib.mkIf config.mine.flatpak.${name}.enable moduleConfig;
}
