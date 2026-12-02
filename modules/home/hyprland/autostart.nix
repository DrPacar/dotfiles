{
  pkgs,
  lib,
  osConfig,
  ...
}: let
  inherit (import ./_lib.nix {inherit lib;}) luaFunc;
  tsEnabled = osConfig.client.tailscale.enable or false;
in {
  services.hyprpolkitagent.enable = true;

  wayland.windowManager.hyprland.settings.on = [
    {
      _args = [
        "hyprland.start"
        (luaFunc (
          ''
            hl.exec_cmd("noctalia")
          ''
          + lib.optionalString tsEnabled ''
            hl.exec_cmd("${pkgs.trayscale}/bin/trayscale --hide-window")
          ''
        ))
      ];
    }
  ];
}
