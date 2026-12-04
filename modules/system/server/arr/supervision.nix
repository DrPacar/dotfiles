# Liveness supervision registrations for the media stack (consumed by server-supervisor).
# Long-running units get systemd restart defaults, failure alerts and probe-driven
# restarts (probes are derived from each service's local Uptime Kuma monitors);
# setup/sync oneshots and timers only alert when they fail.
{
  config,
  lib,
  ...
}: let
  inherit (lib) mkIf mkMerge optional optionals;
  cfg = config.server.arr;
  notifyEnabled = config.server.notify.enable or false;
  arrNotifications = cfg.notifications.enable && notifyEnabled;
in {
  config = mkIf cfg.enable (mkMerge [
    (mkIf cfg.jellyfin.enable {
      server.services.jellyfin.health = {
        units = ["jellyfin.service"];
        notifyUnits = optional cfg.jellyfin.plugins.openSubtitles "jellyfin-opensubtitles-sync.service";
        # Library scans and plugin loading can keep the first request slow
        startGraceSec = 300;
      };
    })

    (mkIf cfg.sonarr.enable {
      server.services.sonarr.health = {
        units = ["sonarr.service"];
        notifyUnits = optional arrNotifications "sonarr-notify-sync.service";
      };
    })

    (mkIf cfg.radarr.enable {
      server.services.radarr.health = {
        units = ["radarr.service"];
        notifyUnits = optional arrNotifications "radarr-notify-sync.service";
      };
    })

    (mkIf cfg.prowlarr.enable {
      server.services.prowlarr.health.units = ["prowlarr.service"];
    })

    (mkIf cfg.bazarr.enable {
      server.services.bazarr.health = {
        units = ["bazarr.service"];
        notifyUnits =
          ["bazarr-setup-profile.service"]
          ++ optional cfg.jellyfin.enable "bazarr-jellyfin-sync.service";
      };
    })

    (mkIf cfg.seerr.enable {
      server.services.seerr.health = {
        units = ["seerr.service"];
        notifyUnits =
          map (n: "seerr-${n}.service") [
            "env"
            "jellyfin"
            "libraries"
            "radarr"
            "setup"
            "sonarr"
            "user-settings"
          ]
          ++ optional notifyEnabled "seerr-ntfy-webhook.service";
        startGraceSec = 180;
      };
    })

    (mkIf cfg.flaresolverr.enable {
      server.services.flaresolverr.health.units = ["flaresolverr.service"];
    })

    (mkIf cfg.qbittorrent.enable {
      server.services.qbittorrent.health.notifyUnits =
        optional (cfg.qbittorrent.stalledCleaner.enable && (cfg.sonarr.enable || cfg.radarr.enable)) "arr-stalled-cleaner.service";
    })

    # The WireGuard namespace keeps its dedicated watchdog (handshake age, NAT-PMP
    # lease recovery); the supervisor only adds failure alerts and revival.
    (mkIf cfg.vpn.enable {
      server.services.arr-vpn = {
        name = "Arr VPN (${cfg.vpn.namespace})";
        health = {
          units =
            ["${cfg.vpn.namespace}.service"]
            ++ optional (cfg.vpn.portForwarding.enable && cfg.qbittorrent.enable) "protonvpn-port-forward.service";
          notifyUnits = optional cfg.vpn.watchdog.enable "${cfg.vpn.namespace}-watchdog.service";
          probes = [];
        };
      };
    })

    (mkIf (cfg.recyclarr.enable && (cfg.radarr.enable || cfg.sonarr.enable)) {
      server.services.recyclarr = {
        name = "Recyclarr";
        health.notifyUnits = [
          "recyclarr.service"
          "recyclarr-cleanup-profiles.service"
        ];
      };
    })

    (mkIf cfg.backup.enable {
      server.services.arr-backup = {
        name = "Arr Backup";
        health.notifyUnits = ["arr-backup.service"];
      };
    })
  ]);
}
