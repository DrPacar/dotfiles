{config, ...}: {
  programs.ghostty = {
    enable = true;
    settings = {
      # Theme & Appearance
      theme = "TokyoNight";
      background-opacity = 0.92;
      background-blur-radius = 20;

      # Typography & Ligatures
      font-family = "JetBrainsMono Nerd Font";
      font-size = 13;
      font-feature = [
        "calt"
        "liga"
        "dlig"
        "zero"
      ];

      # Window & Hyprland Integration
      window-decoration = false;
      gtk-titlebar = false;
      window-theme = "dark";
      window-padding-x = 12;
      window-padding-y = 10;
      window-padding-balance = true;

      # Mouse & Cursor Behavior
      cursor-style = "block";
      cursor-style-blink = false;
      cursor-click-to-move = true;
      mouse-hide-while-typing = true;

      # Clipboard & Selection
      # Programs in the terminal, including remote ones over SSH, must ask
      # before reading the clipboard (it holds passwords from Bitwarden).
      clipboard-read = "ask";
      clipboard-paste-protection = true;
      clipboard-trim-trailing-spaces = true;

      # Splits & Focus
      unfocused-split-opacity = 0.8;

      # Shell Integration & Long-running command notifications
      shell-integration = "detect";
      # ssh installs Ghostty's terminfo on the remote host, falling back
      # to TERM=xterm-256color where that is not possible.
      shell-integration-features = "ssh-terminfo,ssh-env";
      notify-on-command-finish = "unfocused";
      notify-on-command-finish-action = "notify";
      notify-on-command-finish-after = "10s";

      # Window & Process Lifecycle
      # One instance keeps running (systemd user service), so new windows
      # from `ghostty +new-window` open instantly and pick up config reloads.
      confirm-close-surface = false;
      quit-after-last-window-closed = false;
    };
  };

  # Default terminal for desktop entries with Terminal=true (nvim for text
  # files, etc.). Without it GLib picks the first terminal it knows, such
  # as GNOME Console or xterm.
  xdg.terminal-exec = {
    enable = true;
    settings.default = ["com.mitchellh.ghostty.desktop"];
  };

  # Start the instance with the session instead of on the first window
  xdg.configFile."systemd/user/graphical-session.target.wants/app-com.mitchellh.ghostty.service".source = "${config.programs.ghostty.package}/share/systemd/user/app-com.mitchellh.ghostty.service";
}
