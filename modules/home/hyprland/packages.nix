{pkgs, ...}: {
  home.packages = with pkgs; [
    wl-clipboard
    libnotify
    pavucontrol
  ];
}
