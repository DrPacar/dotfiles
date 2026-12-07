{
  lib,
  mod,
  ...
}: {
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
    "thunderbird"
    "typst"
    "latex"
    "kdeconnect"
    "packages"

    # gui
    "hyprland"
  ];

  home.username = "luka";
  home.homeDirectory = "/home/luka";

  home.stateVersion = "24.05";
}
