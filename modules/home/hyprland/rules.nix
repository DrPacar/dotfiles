_: {
  wayland.windowManager.hyprland.settings = {
    window_rule = [
      # Global window defaults: prevent unrequested maximize states and keep fullscreen awake
      {
        match.class = ".*";
        idle_inhibit = "fullscreen";
        suppress_event = "maximize";
      }

      # System settings, connectivity, and KDE Connect dialogs
      {
        match.class = "^(pavucontrol|org.pulseaudio.pavucontrol|nm-connection-editor|blueman-manager|org.kde.kdeconnect.*)$";
        float = true;
        center = true;
        persistent_size = true;
      }

      # Authentication prompts & pinentry
      {
        match.class = "^(hyprpolkitagent|polkit-gnome-authentication-agent-1|org.kde.polkit-kde-authentication-agent-1|pinentry.*)$";
        float = true;
        center = true;
        dim_around = true;
        stay_focused = true;
      }

      # Standard file dialogs, XDG portals, and Yazi terminal file picker
      {
        match.title = "^(Open File|Save File|Choose Files|File Operation Progress|Confirm to replace files)$";
        float = true;
        center = true;
      }
      {
        match.class = "^(xdg-desktop-portal-.*)$";
        float = true;
      }
      {
        match.class = "^(org\\.yazi\\.filepicker|yazi-picker)$";
        float = true;
        center = true;
        size = "1100 700";
        dim_around = true;
      }

      # Drag & drop helper
      {
        match.class = "^(ripdrag|.*ripdrag.*)$";
        float = true;
        pin = true;
      }

      # Noctalia shell settings window
      {
        match.class = "^(dev.noctalia.Noctalia)$";
        float = true;
        center = true;
        size = "1080 920";
      }

      # Media viewers & browser Picture-in-Picture
      {
        match.title = "^(Picture-in-Picture)$";
        float = true;
        pin = true;
        move = "100%-w-20 100%-h-20";
        opaque = true;
        keep_aspect_ratio = true;
        no_initial_focus = true;
      }
      {
        match.class = "^(mpv|imv)$";
        float = true;
        center = true;
        opaque = true;
        no_blur = true;
      }

      # JetBrains IDEs (XWayland): keep code sharp and prevent popup/tooltip focus glitches
      {
        match.class = "^(jetbrains-.*)$";
        opaque = true;
        no_blur = true;
      }
      {
        match = {
          class = "^(jetbrains-.*)$";
          title = "^(win.*)$";
        };
        no_initial_focus = true;
        no_anim = true;
      }
      {
        match = {
          class = "^(jetbrains-.*)$";
          title = "^(Welcome to .*|Confirm Exit|Tip of the Day)$";
        };
        float = true;
        center = true;
      }
      # Large dialogs (title may carry the project name, e.g. "Settings – foo"):
      # IntelliJ asks for the whole screen when it has no saved size
      {
        match = {
          class = "^(jetbrains-.*)$";
          title = "^(Settings.*|Structure.*|.*Project Structure.*)$";
        };
        float = true;
        center = true;
        size = "1600 1000";
        persistent_size = true;
      }

      # Gaming: low latency, tearing permitted, no compositor blur/shadow overhead
      {
        match.class = "^(steam_app_.*|gamescope|org\\.vinegarhq\\.Sober)$";
        immediate = true;
        opaque = true;
        no_blur = true;
        no_shadow = true;
        no_anim = true;
      }
      {
        match.class = "^(org\\.prismlauncher\\.PrismLauncher)$";
        opaque = true;
        no_blur = true;
      }
      {
        match = {
          class = "^(steam)$";
          title = "^(Friends List|Steam Settings|Special Offers|Properties.*|Create or select new Steam library folder)$";
        };
        float = true;
        center = true;
      }

      # Virtualization & graphics tools: keep renders/color accurate and unblurred
      {
        match = {
          class = "^(\\.virt-manager-wrapped|virt-manager)$";
          title = "^(.* on QEMU/KVM)$";
        };
        opaque = true;
        no_blur = true;
      }
      {
        match.class = "^(gimp|Gimp.*)$";
        opaque = true;
        no_blur = true;
      }
      {
        match = {
          class = "^(gimp|Gimp.*)$";
          title = "^(Save Image|Export Image|Open Image|Scale Image)$";
        };
        float = true;
        center = true;
      }
    ];

    layer_rule = [
      {
        match.namespace = "^(noctalia-.*)$";
        no_anim = true;
        blur = true;
        ignore_alpha = 0.5;
        blur_popups = true;
      }
    ];
  };
}
