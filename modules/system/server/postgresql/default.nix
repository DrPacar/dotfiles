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
  inherit (import ../_lib.nix) mkResourceServiceConfig;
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
          log_parameter_max_length = pCfg.logging.logParameterMaxLength;
        }
        pCfg.extraSettings
      ];
    };

    systemd.services.postgresql.serviceConfig = mkResourceServiceConfig lib pCfg.resources;

    server.infraChecks = [
      {
        key = "postgresql";
        label = "PostgreSQL";
        type = "tcp";
        inherit (pCfg) port;
        order = 10;
      }
    ];

    server.services.postgresql = {
      name = "PostgreSQL";
      inherit (pCfg) port;
      monitors = [
        {
          name = "PostgreSQL";
          type = "port";
          hostname = "127.0.0.1";
          inherit (pCfg) port;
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
      health = {
        units = lib.optional pCfg.watchdog.enable "postgresql.service";
        # Creates the databases/roles the stack depends on
        notifyUnits = ["postgresql-setup.service"];
        inherit (pCfg.watchdog) failureThreshold startGraceSec;
        inherit (pg) notifyBin;
        # pg_isready needs no credentials and reports "rejecting connections"
        # during crash recovery, which the start grace period absorbs.
        probes = [
          {
            name = "Query readiness";
            type = "command";
            command = [
              "${config.services.postgresql.package}/bin/pg_isready"
              "--host=/run/postgresql"
              "--port=${toString pCfg.port}"
              "--timeout=5"
              "--quiet"
            ];
            timeout = 10;
          }
        ];
      };
    };
  };
}
