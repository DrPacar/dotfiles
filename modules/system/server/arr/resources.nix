{
  config,
  lib,
  ...
}: let
  inherit (lib) mkIf mkOption optional optionals optionalAttrs types;
  cfg = config.server.arr;
  notifyEnabled = config.server.notify.enable or false;

  arrUnits =
    optionals cfg.jellyfin.enable (
      ["jellyfin"]
      ++ optional cfg.jellyfin.plugins.openSubtitles "jellyfin-opensubtitles-sync"
    )
    ++ optionals cfg.qbittorrent.enable (
      ["qbittorrent"]
      ++ optional cfg.vpn.enable "qbittorrent-webui-proxy"
      ++ optional (cfg.vpn.enable && cfg.vpn.portForwarding.enable) "protonvpn-port-forward"
      ++ optional (cfg.qbittorrent.stalledCleaner.enable && (cfg.sonarr.enable || cfg.radarr.enable)) "arr-stalled-cleaner"
    )
    ++ optionals cfg.radarr.enable (
      ["radarr"]
      ++ optional (cfg.notifications.enable && notifyEnabled) "radarr-notify-sync"
    )
    ++ optionals cfg.sonarr.enable (
      ["sonarr"]
      ++ optional (cfg.notifications.enable && notifyEnabled) "sonarr-notify-sync"
    )
    ++ optional cfg.prowlarr.enable "prowlarr"
    ++ optionals cfg.bazarr.enable (
      ["bazarr" "bazarr-setup-profile"]
      ++ optional cfg.jellyfin.enable "bazarr-jellyfin-sync"
    )
    ++ optionals cfg.seerr.enable (
      [
        "seerr"
        "seerr-env"
        "seerr-jellyfin"
        "seerr-libraries"
        "seerr-radarr"
        "seerr-setup"
        "seerr-sonarr"
        "seerr-user-settings"
      ]
      ++ optional notifyEnabled "seerr-ntfy-webhook"
    )
    ++ optionals (cfg.recyclarr.enable && (cfg.radarr.enable || cfg.sonarr.enable)) [
      "recyclarr"
      "recyclarr-cleanup-profiles"
    ]
    ++ optional cfg.flaresolverr.enable "flaresolverr"
    ++ optional (cfg.backup.enable && (cfg.jellyfin.enable || cfg.qbittorrent.enable || cfg.radarr.enable || cfg.sonarr.enable || cfg.prowlarr.enable || cfg.bazarr.enable || cfg.seerr.enable)) "arr-backup";
in {
  options.server.arr.resources = {
    enable = mkOption {
      type = types.bool;
      default = true;
      example = false;
      description = "Whether to enable cgroup resource management slice (arr.slice) for media stack services.";
    };

    cpuWeight = mkOption {
      type = types.ints.between 1 10000;
      default = 50;
      description = ''
        Relative CPU weight (1 to 10000, default 100).
        Values below 100 ensure the interactive desktop environment takes priority during resource contention.
      '';
    };

    ioWeight = mkOption {
      type = types.ints.between 1 10000;
      default = 50;
      description = ''
        Relative block I/O weight (1 to 10000, default 100).
        Values below 100 reduce disk starvation for interactive applications during heavy torrenting or unpack operations.
      '';
    };

    memoryHigh = mkOption {
      type = types.nullOr types.str;
      default = "75%";
      description = ''
        Soft memory threshold (e.g., "75%" or "8G").
        When exceeded, systemd aggressively reclaims page cache and throttles allocation without invoking the OOM killer.
      '';
    };

    memoryMax = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = ''
        Hard memory ceiling (e.g., "90%" or "16G").
        If exceeded and memory cannot be reclaimed, processes in the slice will be terminated by the kernel OOM killer.
        Default is null (unrestricted ceiling).
      '';
    };
  };

  config = mkIf (cfg.enable && cfg.resources.enable) {
    systemd.slices.arr = {
      description = "Media and Automation Stack Slice";
      sliceConfig =
        {
          CPUWeight = cfg.resources.cpuWeight;
          IOWeight = cfg.resources.ioWeight;
        }
        // optionalAttrs (cfg.resources.memoryHigh != null) {
          MemoryHigh = cfg.resources.memoryHigh;
        }
        // optionalAttrs (cfg.resources.memoryMax != null) {
          MemoryMax = cfg.resources.memoryMax;
        };
    };

    systemd.services = lib.genAttrs arrUnits (_: {
      serviceConfig.Slice = "arr.slice";
    });
  };
}
