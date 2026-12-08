{
  lib,
  osConfig,
  pkgs,
  ...
}: let
  syncShared = pkgs.writers.writePython3Bin "kdeconnect-sync-shared" {
    makeWrapperArgs = ["--prefix" "PATH" ":" "${pkgs.systemd}/bin"];
  } (builtins.readFile ./sync-shared.py);

  # Discovery relies on UDP broadcasts that Wi-Fi drops, so each computer
  # reaches the other devices at fixed addresses instead: over Tailscale anywhere,
  # over the LAN at home when Tailscale is off. KDE Connect only takes IPs;
  # the LAN ones are DHCP reservations on the router.
  computers = {
    lighthouse = {
      tailscale = "100.64.0.2";
      lan = "192.168.0.5";
    };
    raindrop = {
      tailscale = "100.64.0.3";
      lan = "192.168.0.6";
    };
    # iPhone; not a NixOS host, so it is only ever a peer
    lantern = {
      tailscale = "100.64.0.4";
      lan = "192.168.0.7";
    };
  };

  peerAddresses =
    lib.concatLists (lib.mapAttrsToList (_: c: [c.tailscale c.lan])
      (removeAttrs computers [osConfig.networking.hostName]));

  # QSettings stores a string list as "a, b"
  customDevices = "customDevices=${lib.concatStringsSep ", " peerAddresses}";
in {
  # kdeconnectd rewrites its config file, so only this one key is managed.
  # The daemon is stopped while editing so it cannot write its old state back.
  home.activation.kdeconnectPeers = lib.hm.dag.entryAfter ["writeBoundary"] ''
    config="$HOME/.config/kdeconnect/config"
    line=${lib.escapeShellArg customDevices}
    if ! ${pkgs.gnugrep}/bin/grep -qxF "$line" "$config" 2>/dev/null; then
      was_active=
      if ${pkgs.systemd}/bin/systemctl --user is-active --quiet kdeconnect.service; then
        was_active=1
        run ${pkgs.systemd}/bin/systemctl --user stop kdeconnect.service
      fi
      if [ -z "''${DRY_RUN:-}" ]; then
        mkdir -p "$(dirname "$config")"
        if ${pkgs.gnugrep}/bin/grep -q '^customDevices=' "$config" 2>/dev/null; then
          ${pkgs.gnused}/bin/sed -i "s|^customDevices=.*|$line|" "$config"
        elif ${pkgs.gnugrep}/bin/grep -q '^\[General\]' "$config" 2>/dev/null; then
          ${pkgs.gnused}/bin/sed -i "/^\[General\]/a $line" "$config"
        else
          printf '[General]\n%s\n' "$line" >> "$config"
        fi
      fi
      if [ -n "$was_active" ]; then
        run ${pkgs.systemd}/bin/systemctl --user start kdeconnect.service
      fi
    fi
  '';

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
}
