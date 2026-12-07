{pkgs, ...}: let
  syncShared = pkgs.writers.writePython3Bin "kdeconnect-sync-shared" {
    makeWrapperArgs = ["--prefix" "PATH" ":" "${pkgs.systemd}/bin"];
  } (builtins.readFile ./sync-shared.py);
in {
  services.kdeconnect = {
    enable = true;
    indicator = true;
  };

  # Automatically create and sync per-device ~/shared/<deviceName> folders
  systemd.user.services.kdeconnect-sync-shared = {
    Unit = {
      Description = "Sync KDE Connect device shared folders to ~/shared/<deviceName>";
      After = ["kdeconnect.service"];
    };
    Service = {
      Type = "oneshot";
      ExecStart = "${syncShared}/bin/kdeconnect-sync-shared";
    };
    Install.WantedBy = ["default.target"];
  };

  # Trigger folder sync whenever trusted_devices is modified
  systemd.user.paths.kdeconnect-sync-shared = {
    Unit = {
      Description = "Watch KDE Connect trusted_devices for changes";
    };
    Path = {
      PathModified = "%h/.config/kdeconnect/trusted_devices";
      Unit = "kdeconnect-sync-shared.service";
    };
    Install.WantedBy = ["default.target"];
  };

  # Nautilus file manager right-click integration
  xdg.dataFile."nautilus/scripts/Send via KDE Connect" = {
    executable = true;
    text = ''
      #!/usr/bin/env bash
      for file in "$@"; do
        kdeconnect-handler "$file" &
      done
    '';
  };
}
