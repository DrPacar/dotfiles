{
  lib,
  osConfig,
  ...
}: let
  monitors =
    map (m: {
      inherit (m) output mode position scale;
    })
    (osConfig.displays.monitors or [
      {
        output = "";
        mode = "preferred";
        position = "auto";
        scale = 1;
      }
    ]);

  workspaces =
    map (
      w:
        {inherit (w) workspace;}
        // lib.optionalAttrs ((w.monitor or null) != null) {inherit (w) monitor;}
        // lib.optionalAttrs (w.default or false) {default = true;}
    )
    (osConfig.displays.workspaces or []);
  drmDevices = osConfig.displays.drmDevices or [];
in {
  wayland.windowManager.hyprland = {
    enable = true;
    package = null; # Use system package from NixOS module
    # Portals and their routing come from the NixOS module; a second,
    # unconfigured portal setup here only triggered a warning.
    portalPackage = null;
    configType = "lua";

    settings = {
      monitor = monitors;
      workspace_rule = workspaces;

      env = map (pair: {_args = pair;}) (
        lib.optional (drmDevices != []) ["AQ_DRM_DEVICES" (lib.concatStringsSep ":" (lib.imap0 (i: _: "/dev/dri/aq-gpu${toString i}") drmDevices))]
        ++ [
          ["XDG_CURRENT_DESKTOP" "Hyprland"]
          ["XDG_SESSION_TYPE" "wayland"]
          ["XDG_SESSION_DESKTOP" "Hyprland"]
          ["QT_QPA_PLATFORM" "wayland;xcb"]
          ["QT_WAYLAND_DISABLE_WINDOWDECORATION" "1"]
          ["QT_AUTO_SCREEN_SCALE_FACTOR" "1"]
          ["GDK_BACKEND" "wayland,x11,*"]
          ["CLUTTER_BACKEND" "wayland"]
          ["HYPRCURSOR_THEME" "Bibata-Modern-Classic"]
          ["HYPRCURSOR_SIZE" "24"]
          ["XCURSOR_THEME" "Bibata-Modern-Classic"]
          ["XCURSOR_SIZE" "24"]
          ["NIXOS_OZONE_WL" "1"]
          ["ELECTRON_OZONE_PLATFORM_HINT" "auto"]
          ["MOZ_ENABLE_WAYLAND" "1"]
        ]
      );
    };
  };
}
