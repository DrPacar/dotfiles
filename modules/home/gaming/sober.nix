{...}: {
  services.flatpak = {
    remotes = [
      {
        name = "flathub";
        location = "https://dl.flathub.org/repo/flathub.flatpakrepo";
      }
    ];

    packages = [
      "org.vinegarhq.Sober"
    ];

    # Sober refuses to launch once outdated relative to Flathub/Roblox protocol versions
    update = {
      onActivation = true;
      auto = {
        enable = true;
        onCalendar = "daily";
      };
    };
  };

  xdg.dataFile."flatpak/overrides/org.vinegarhq.Sober".text = ''
    [Context]
    filesystems=/run/current-system/sw/share/icons:ro;

    [Environment]
    GDK_BACKEND=wayland,x11
  '';

  home.shellAliases = {
    sober = "flatpak run --user org.vinegarhq.Sober";
  };
}
