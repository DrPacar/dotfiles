# Backup self-registration for server services.
#
# Each server module declares what must survive a disk loss (state paths, live
# SQLite databases, PostgreSQL) right next to the service that owns the data.
# When the host runs the restic backup client, the registrations are forwarded to
# `backup.client`, so host configurations only list host-specific data (e.g. /data).
{
  config,
  lib,
  options,
  ...
}: let
  inherit (lib) mkIf mkOption types;
  cfg = config.server;
  bCfg = cfg.backup;
in {
  options.server.backup = {
    enable = mkOption {
      type = types.bool;
      default = config.backup.client.enable or false;
      defaultText = lib.literalExpression "config.backup.client.enable";
      description = "Forward service backup registrations (paths, excludes, databases) into backup.client.";
    };

    paths = mkOption {
      type = types.listOf types.str;
      default = [];
      description = "State paths registered by server services for inclusion in backups.";
    };

    exclude = mkOption {
      type = types.listOf types.str;
      default = [];
      description = "Exclude patterns registered by server services (regenerable caches inside registered paths).";
    };

    sqlite = mkOption {
      type = types.listOf (types.submodule {
        options = {
          path = mkOption {
            type = types.str;
            description = "Live SQLite database file.";
          };
          destName = mkOption {
            type = types.str;
            description = "File name of the consistent snapshot copy.";
          };
        };
      });
      default = [];
      description = "Live SQLite databases snapshotted with `.backup` before each run.";
    };

    postgresql = mkOption {
      type = types.bool;
      default = false;
      description = "Whether a pre-backup pg_dumpall is required (set by modules whose data lives in PostgreSQL).";
    };
  };

  config = lib.optionalAttrs (options ? backup) {
    assertions = [
      {
        assertion = !(cfg.enable && bCfg.enable) || lib.all (p: lib.hasPrefix "/" p) bCfg.paths;
        message = "server.backup.paths must only contain absolute paths.";
      }
    ];

    backup.client = mkIf (cfg.enable && bCfg.enable) {
      inherit (bCfg) paths;
      exclude = mkIf (bCfg.exclude != []) bCfg.exclude;
      databases = {
        inherit (bCfg) sqlite;
        postgresql.enable = mkIf bCfg.postgresql true;
      };
    };
  };
}
