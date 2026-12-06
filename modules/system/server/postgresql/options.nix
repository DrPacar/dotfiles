{
  config,
  lib,
  ...
}: let
  inherit (lib) mkEnableOption mkOption types;
  inherit
    (import ../_lib.nix)
    mkNotificationOptions
    mkResourceOptions
    mkWatchdogOptions
    ;
in {
  options.server.postgresql = {
    enable = mkOption {
      type = types.bool;
      default = false;
      description = "Enable PostgreSQL NVMe/RAM performance tuning, resource guardrails, liveness supervision, and postgres-ctl CLI.";
    };

    port = mkOption {
      type = types.port;
      default = 5432;
      description = "TCP/Unix socket port used by PostgreSQL for health checks and CLI diagnostics.";
    };

    memory = {
      sharedBuffers = mkOption {
        type = types.str;
        default = "1536MB";
        description = "Dedicated shared buffer pool size for PostgreSQL (shared_buffers).";
      };

      effectiveCacheSize = mkOption {
        type = types.str;
        default = "6GB";
        description = "Planner estimate of total memory available for disk caching across PostgreSQL and OS page cache.";
      };

      workMem = mkOption {
        type = types.str;
        default = "16MB";
        description = "Maximum memory used per internal sort or hash operation before spilling to temporary disk files.";
      };

      maintenanceWorkMem = mkOption {
        type = types.str;
        default = "256MB";
        description = "Maximum memory used by maintenance operations such as VACUUM, CREATE INDEX, and vector index builds.";
      };

      hugePages = mkOption {
        type = types.enum [
          "on"
          "off"
          "try"
        ];
        default = "try";
        description = "Whether PostgreSQL requests OS huge pages for shared memory.";
      };
    };

    wal = {
      walBuffers = mkOption {
        type = types.str;
        default = "16MB";
        description = "Shared memory size used for write-ahead log buffers.";
      };

      minWalSize = mkOption {
        type = types.str;
        default = "256MB";
        description = "Minimum WAL disk usage retained before recycling old WAL segments.";
      };

      maxWalSize = mkOption {
        type = types.str;
        default = "2GB";
        description = "Maximum WAL size between automatic checkpoints.";
      };

      checkpointCompletionTarget = mkOption {
        type = types.float;
        default = 0.9;
        description = "Fraction of checkpoint interval over which dirty buffer writes are spread.";
      };

      compression = mkOption {
        type = types.enum [
          "off"
          "on"
          "pglz"
          "lz4"
          "zstd"
        ];
        default = "zstd";
        description = "Compression algorithm applied to full-page images written into WAL.";
      };
    };

    planner = {
      randomPageCost = mkOption {
        type = types.float;
        default = 1.1;
        description = "Planner cost estimate for a non-sequentially fetched disk page (1.1 suits NVMe/SSD storage).";
      };

      effectiveIoConcurrency = mkOption {
        type = types.ints.positive;
        default = 200;
        description = "Number of concurrent disk I/O operations PostgreSQL assumes storage can sustain (200 suits NVMe SSDs).";
      };
    };

    workers = {
      maxConnections = mkOption {
        type = types.ints.positive;
        default = 100;
        description = "Maximum number of concurrent client connections allowed by PostgreSQL.";
      };

      maxWorkerProcesses = mkOption {
        type = types.ints.positive;
        default = 6;
        description = "Maximum total background worker processes PostgreSQL may spawn.";
      };

      maxParallelWorkers = mkOption {
        type = types.ints.positive;
        default = 4;
        description = "Maximum number of parallel workers active across all queries simultaneously.";
      };

      maxParallelWorkersPerGather = mkOption {
        type = types.ints.unsigned;
        default = 2;
        description = "Maximum parallel worker processes per Gather/Gather Merge query node.";
      };

      maxParallelMaintenanceWorkers = mkOption {
        type = types.ints.unsigned;
        default = 2;
        description = "Maximum parallel workers spawned by utility maintenance commands such as CREATE INDEX and VACUUM.";
      };
    };

    autovacuum = {
      vacuumScaleFactor = mkOption {
        type = types.float;
        default = 0.05;
        description = "Fraction of table tuples modified before autovacuum triggers a VACUUM.";
      };

      analyzeScaleFactor = mkOption {
        type = types.float;
        default = 0.02;
        description = "Fraction of table tuples modified before autovacuum triggers an ANALYZE.";
      };
    };

    logging = {
      logMinDurationStatement = mkOption {
        type = types.int;
        default = 1000;
        description = "Log SQL statements running longer than this duration in milliseconds (-1 disables slow-query logging).";
      };

      logParameterMaxLength = mkOption {
        type = types.int;
        default = 0;
        description = "Maximum bytes of each bind parameter value logged with a statement (0 omits values, -1 logs them in full). Keeps row data out of the journal and bulk inserts from flooding it.";
      };
    };

    resources = mkResourceOptions {
      inherit lib;
      serviceName = "postgresql.service";
      cpuWeight = 80;
      ioWeight = 80;
      memoryHigh = "2G";
      memoryMax = "3G";
    };

    cli.enable = mkEnableOption "postgres-ctl CLI helper for status, health checks, statistics, and maintenance" // {default = true;};

    watchdog = mkWatchdogOptions {
      inherit lib;
      serviceName = "PostgreSQL responsiveness";
    };

    notifications = mkNotificationOptions {
      inherit lib config;
      serviceName = "PostgreSQL";
    };

    extraSettings = mkOption {
      type = types.attrsOf (types.oneOf [
        types.bool
        types.float
        types.int
        types.str
      ]);
      default = {};
      description = "Additional postgresql.conf settings merged into services.postgresql.settings.";
    };
  };
}
