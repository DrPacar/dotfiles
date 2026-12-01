{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf;
  cfg = config.server;
  pCfg = cfg.postgresql;
  pg = import ./_lib.nix {inherit config lib pkgs;};

  watchdogScript = pkgs.writeShellApplication {
    name = "postgres-watchdog";
    runtimeInputs = with pkgs; [
      systemd
      postgresql
      coreutils
      util-linux
    ];
    runtimeEnv =
      pg.commonEnv
      // {
        FAILURE_THRESHOLD = toString pCfg.watchdog.failureThreshold;
        NOTIFY_BIN = pg.notifyBin;
      };
    text = builtins.readFile ./scripts/watchdog.sh;
  };
in {
  config = mkIf (cfg.enable && pCfg.enable) {
    assertions = [
      {
        assertion = pCfg.workers.maxParallelWorkers <= pCfg.workers.maxWorkerProcesses;
        message = "server.postgresql: 'workers.maxParallelWorkers' must not exceed 'workers.maxWorkerProcesses'.";
      }
      {
        assertion = pCfg.workers.maxParallelWorkersPerGather <= pCfg.workers.maxParallelWorkers;
        message = "server.postgresql: 'workers.maxParallelWorkersPerGather' must not exceed 'workers.maxParallelWorkers'.";
      }
      {
        assertion = pCfg.workers.maxParallelMaintenanceWorkers <= pCfg.workers.maxParallelWorkers;
        message = "server.postgresql: 'workers.maxParallelMaintenanceWorkers' must not exceed 'workers.maxParallelWorkers'.";
      }
      {
        assertion = pCfg.wal.checkpointCompletionTarget > 0.0 && pCfg.wal.checkpointCompletionTarget <= 1.0;
        message = "server.postgresql: 'wal.checkpointCompletionTarget' must be in (0.0, 1.0].";
      }
    ];

    services.postgresql.settings = lib.mkMerge [
      {
        shared_buffers = pCfg.memory.sharedBuffers;
        effective_cache_size = pCfg.memory.effectiveCacheSize;
        work_mem = pCfg.memory.workMem;
        maintenance_work_mem = pCfg.memory.maintenanceWorkMem;
        huge_pages = pCfg.memory.hugePages;

        wal_buffers = pCfg.wal.walBuffers;
        min_wal_size = pCfg.wal.minWalSize;
        max_wal_size = pCfg.wal.maxWalSize;
        checkpoint_completion_target = pCfg.wal.checkpointCompletionTarget;
        wal_compression = pCfg.wal.compression;

        random_page_cost = pCfg.planner.randomPageCost;
        effective_io_concurrency = pCfg.planner.effectiveIoConcurrency;

        max_connections = pCfg.workers.maxConnections;
        max_worker_processes = pCfg.workers.maxWorkerProcesses;
        max_parallel_workers = pCfg.workers.maxParallelWorkers;
        max_parallel_workers_per_gather = pCfg.workers.maxParallelWorkersPerGather;
        max_parallel_maintenance_workers = pCfg.workers.maxParallelMaintenanceWorkers;

        autovacuum_vacuum_scale_factor = pCfg.autovacuum.vacuumScaleFactor;
        autovacuum_analyze_scale_factor = pCfg.autovacuum.analyzeScaleFactor;

        log_min_duration_statement = pCfg.logging.logMinDurationStatement;
      }
      pCfg.extraSettings
    ];

    systemd.services = lib.mkMerge [
      (mkIf pCfg.resources.enable {
        postgresql.serviceConfig = {
          CPUWeight = pCfg.resources.cpuWeight;
          IOWeight = pCfg.resources.ioWeight;
          MemoryHigh = pCfg.resources.memoryHigh;
          MemoryMax = pCfg.resources.memoryMax;
        };
      })
      (mkIf pCfg.watchdog.enable {
        postgres-watchdog = {
          description = "Health check and auto-recovery for PostgreSQL";
          serviceConfig = {
            Type = "oneshot";
            RuntimeDirectory = "postgres-watchdog";
            RuntimeDirectoryPreserve = "yes";
            ExecStart = "${watchdogScript}/bin/postgres-watchdog";
          };
        };
      })
    ];

    systemd.timers.postgres-watchdog = mkIf pCfg.watchdog.enable {
      description = "Timer for PostgreSQL health check";
      wantedBy = ["timers.target"];
      timerConfig = {
        OnBootSec = "2m";
        OnUnitActiveSec = pCfg.watchdog.interval;
        RandomizedDelaySec = "10s";
      };
    };
  };
}
