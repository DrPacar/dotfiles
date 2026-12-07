{pkgs, ...}: {
  programs.yazi.extraPackages = with pkgs; [
    wl-clipboard # Clipboard keybindings
    ripdrag # Drag and drop
    libnotify # notify-send after copying
    mpv # Video and audio opener
  ];
}
