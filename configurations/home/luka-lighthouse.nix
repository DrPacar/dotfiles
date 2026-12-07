{
  lib,
  mod,
  ...
}: let
  mkLockClock = output: cx: cy: {
    type = "clock";
    inherit output cx cy;
    box_width = 0.0;
    box_height = 0.0;
    settings = {
      clock_style = "digital";
      format = "{:%H:%M}";
      color = "primary";
      shadow = true;
      center_text = true;
    };
  };

  mkLockLoginBox = output: cx: cy: {
    type = "login_box";
    inherit output cx cy;
    box_width = 0.0;
    box_height = 0.0;
    settings = {
      layout = "regular";
      show_session_buttons = true;
      show_media = true;
      show_weather = true;
      show_unlock_hint = true;
      background_color = "surface_variant";
      background_opacity = 0.85;
      background_radius = 16.0;
      input_opacity = 0.9;
      input_radius = 8.0;
    };
  };
in {
  imports = lib.concatMap mod [
    # shell
    "base"
    "workstation"
    "terminals/ghostty"
    "dev"
    "ai"

    # applications
    "browsers/firefox-family/zen-browser"
    "media"
    "jetbrains"
    "onlyoffice"
    "gimp"
    "gaming"
    "thunderbird"
    "sweethome3d"
    "typst"
    "latex"
    "kdeconnect"
    "packages"
    "terraform"
    "en-croissant"

    # gui
    "hyprland"
  ];

  # Host-specific lockscreen widget coordinates for lighthouse dual-monitor setup (DP-5 + DP-4)
  programs.noctalia.settings.lockscreen_widgets = {
    enabled = true;
    widget_order = [
      "clock_main"
      "clock_secondary"
      "lockscreen-login-box@DP-5"
      "lockscreen-login-box@DP-4"
    ];
    widget = {
      clock_main = mkLockClock "DP-5" 1280.0 480.0;
      clock_secondary = mkLockClock "DP-4" 960.0 380.0;
      "lockscreen-login-box@DP-5" = mkLockLoginBox "DP-5" 1280.0 840.0;
      "lockscreen-login-box@DP-4" = mkLockLoginBox "DP-4" 960.0 660.0;
    };
  };

  home.username = "luka";
  home.homeDirectory = "/home/luka";

  home.stateVersion = "24.05";
}
