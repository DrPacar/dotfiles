{
  config,
  pkgs,
  lib,
  ...
}: let
  inherit (lib) mkIf;
  cfg = config.server.arr;
  inherit (import ../../_lib.nix) mkHardenedServiceConfig;

  # Filter services that are selected in the backup list AND currently enabled in the arr stack
  activeBackupServices =
    lib.filter (
      svc:
        (svc == "jellyfin" && cfg.jellyfin.enable)
        || (svc == "qbittorrent" && cfg.qbittorrent.enable)
        || (svc == "radarr" && cfg.radarr.enable)
        || (svc == "sonarr" && cfg.sonarr.enable)
        || (svc == "prowlarr" && cfg.prowlarr.enable)
        || (svc == "bazarr" && cfg.bazarr.enable)
        || (svc == "seerr" && cfg.seerr.enable)
    )
    cfg.backup.services;

  backupScript = pkgs.writeShellApplication {
    name = "arr-backup";
    runtimeInputs = with pkgs; [
      bash
      coreutils
      findutils
      gnutar
      zstd
      sqlite
    ];
    text = builtins.readFile ./scripts/backup.sh;
  };
in {
  config = mkIf (cfg.enable && cfg.backup.enable) {
    # Ensure backup directory exists with shared media group permissions
    server.backup.paths = [cfg.backup.destDir];

    systemd.tmpfiles.settings."10-arr-backup" = {
      "${cfg.backup.destDir}".d = {
        mode = "2775";
        user = "root";
        group = cfg.mediaGroup;
      };
    };

    # Oneshot service for backup execution
    systemd.services.arr-backup = {
      description = "Automated Arr Stack database and configuration backup";
      serviceConfig =
        {
          Type = "oneshot";
          User = "root";
          ExecStart = "${backupScript}/bin/arr-backup --dest-dir '${cfg.backup.destDir}' --media-group '${cfg.mediaGroup}' --retention-days ${toString cfg.backup.retentionDays} --services '${lib.concatStringsSep " " activeBackupServices}'";
          Nice = 10;
          IOSchedulingClass = "idle";
        }
        // mkHardenedServiceConfig {
          inherit lib;
          network = false;
          # sqlite3 .backup on WAL databases needs write access to the -shm/-wal files
          writablePaths =
            [cfg.backup.destDir]
            ++ map (d: "-/var/lib/${d}") ["sonarr" "radarr" "prowlarr" "bazarr" "seerr" "jellyfin"];
        };
    };

    # Timer triggering periodic execution
    systemd.timers.arr-backup = {
      description = "Automated Arr Stack backup timer";
      wantedBy = ["timers.target"];
      timerConfig = {
        OnCalendar = cfg.backup.calendar;
        Persistent = true;
      };
    };
  };
}
