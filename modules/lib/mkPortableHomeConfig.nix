# Wrap home-manager config for NixOS (home-manager.users wrapper) or standalone
# mode. NixOS-only extras merge as `wrapHome hmConfig // lib.optionalAttrs ...`.
{ isNixOS, userConfig }:

hmConfig:
if isNixOS then {
  home-manager.users.${userConfig.username} = hmConfig;
} else
  hmConfig
