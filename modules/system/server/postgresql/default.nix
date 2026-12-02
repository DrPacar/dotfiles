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
  inherit (import ../_lib.nix) mkResourceServiceConfig mkWatchdogUnit;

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

  watchdogUnit = mkWatchdogUnit {
    inherit lib;
    name = "postgres-watchdog";
    description = "Health check and auto-recovery for PostgreSQL";
    timerDescription = "Timer for PostgreSQL health check";
    script = watchdogScript;
    interval = pCfg.watchdog.interval;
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

    services.postgresql = {
      enable = lib.mkDefault true;
      settings = lib.mkMerge [
        {
          port = lib.mkDefault pCfg.port;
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
    };

    systemd.services = lib.mkMerge [
      {
        postgresql.serviceConfig = mkResourceServiceConfig lib pCfg.resources;
      }
      (mkIf pCfg.watchdog.enable {
        postgres-watchdog = watchdogUnit.service;
      })
    ];

    systemd.timers.postgres-watchdog = mkIf pCfg.watchdog.enable watchdogUnit.timer;

    server.dashboard.infraChecks = [
      {
        key = "postgresql";
        label = "PostgreSQL";
        type = "tcp";
        port = pCfg.port;
        order = 10;
      }
    ];

    server.services.postgresql = {
      name = "PostgreSQL";
      port = pCfg.port;
      monitors = [
        {
          name = "PostgreSQL";
          type = "port";
          hostname = "127.0.0.1";
          port = pCfg.port;
          retryInterval = 30;
          group = "Netzwerk & Infrastruktur";
          order = 140;
        }
      ];
      check = {
        enable = pCfg.cli.enable;
        order = 110;
        label = "postgres check";
        command = ["postgres-ctl" "check"];
      };
    };
  };
}
