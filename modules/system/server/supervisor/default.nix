{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkDefault mkIf;
  inherit (import ../_lib.nix) mkNotifyBin mkHardenedServiceConfig;
  cfg = config.server;
  sCfg = cfg.supervisor;

  runtimeDir = "/run/server-supervisor";
  failureTemplate = "server-supervisor-failure";

  stripService = lib.removeSuffix ".service";

  allServices = lib.filterAttrs (_: s: s.enable) cfg.services;

  # Services taking part in supervision (long-running units or notify-only units).
  supervised = lib.filterAttrs (_: s: s.health.units != [] || s.health.notifyUnits != []) allServices;

  # Dependencies are evaluated in topological order so a dependency's state from the
  # current pass is known before its dependents are judged.
  sortedKeys = let
    keys = builtins.attrNames supervised;
    dependsOn = a: b: builtins.elem a supervised.${b}.health.dependsOn;
    sorted = lib.toposort dependsOn keys;
  in
    sorted.result or keys;

  cycle = (lib.toposort (a: b: builtins.elem a supervised.${b}.health.dependsOn) (builtins.attrNames supervised)) ? cycle;

  normalizeProbe = svc: p: {
    inherit (p) name type method expectStatus expectBody followRedirects host port query queryType command timeout requireActive;
    inherit (p) url;
    unit =
      if p.unit != null
      then p.unit
      else lib.head svc.health.units;
  };

  serviceEntry = key: let
    svc = supervised.${key};
    h = svc.health;
  in {
    inherit key;
    inherit (svc) name;
    inherit (h) units notifyUnits failureThreshold startGraceSec requireActive dependsOn autoRestart;
    probes = lib.optionals (h.units != []) (map (normalizeProbe svc) h.probes);
    notifyBin = svc.health.notifyBin;
  };

  globalNotifyBin = mkNotifyBin {
    inherit pkgs lib config;
    inherit (sCfg.notifications) enable handler;
    name = "server-supervisor-notify";
    title = "Server Supervisor";
  };

  supervisorConfig = {
    inherit runtimeDir;
    hostname = config.networking.hostName;
    notifyBin = globalNotifyBin;
    settings = {
      inherit (sCfg) intervalSec restartCooldownSec maxProbeRestarts restartWindowSec reminderIntervalSec journalLines probeConcurrency;
      crashLoop = {inherit (sCfg.crashLoop) restarts windowSec;};
      failedRecovery = {inherit (sCfg.failedRecovery) enable initialDelaySec maxDelaySec;};
    };
    services = map serviceEntry sortedKeys;
  };

  configFile = pkgs.writeText "server-supervisor.json" (builtins.toJSON supervisorConfig);

  supervisorBin = pkgs.writeShellApplication {
    name = "server-supervisor";
    runtimeInputs = with pkgs; [
      python3
      systemd
      coreutils
    ];
    runtimeEnv.SUPERVISOR_CONFIG = "${configFile}";
    text = ''
      exec python3 ${./scripts/server-supervisor.py} "$@"
    '';
  };

  # Sandbox shared by the periodic pass and the OnFailure= hook. Root is required to
  # restart units and read journals; the bounding set only keeps DAC_READ_SEARCH so
  # notification handlers can read the ntfy publish token.
  supervisorHardening =
    (mkHardenedServiceConfig {
      inherit lib;
      writablePaths = [runtimeDir];
      capabilities = ["CAP_DAC_READ_SEARCH"];
    })
    // {
      # Journal access for failure context
      SupplementaryGroups = ["systemd-journal"];
    };

  allUnitRefs = lib.unique (lib.concatMap (s: let
    h = s.health;
  in
    h.units ++ h.notifyUnits ++ h.requireActive ++ lib.concatMap (p: lib.optional (p.unit != null) p.unit ++ p.requireActive) h.probes) (builtins.attrValues supervised));

  probeAssertions = lib.concatLists (lib.mapAttrsToList (key: svc:
      map (p: {
        assertion =
          (p.type != "http" || p.url != null)
          && (p.type != "tcp" || p.port != null)
          && (p.type != "dns" || p.query != null)
          && (p.type != "command" || p.command != []);
        message = "server.services.${key}.health.probes (${p.name}): '${p.type}' probes require ${
          {
            http = "'url'";
            tcp = "'port'";
            dns = "'query'";
            command = "a non-empty 'command'";
          }.${
            p.type
          }
        }.";
      })
      svc.health.probes)
    supervised);

  # systemd policy for supervised long-running units. Everything uses mkDefault (or
  # list merging) so explicit upstream/module settings always win.
  unitPolicy = svc:
    lib.genAttrs (map stripService svc.health.units) (_:
      {
        onFailure = ["${failureTemplate}@%n.service"];
      }
      // lib.optionalAttrs svc.health.manageSystemd {
        serviceConfig = {
          Restart = mkDefault "on-failure";
          # Restart without passing through the failed state, so OnFailure= only
          # fires once systemd gives up (start limit), not on every crash.
          RestartMode = mkDefault "direct";
          RestartSec = mkDefault sCfg.systemdDefaults.restartSec;
          RestartSteps = mkDefault sCfg.systemdDefaults.restartSteps;
          RestartMaxDelaySec = mkDefault sCfg.systemdDefaults.restartMaxDelaySec;
        };
        unitConfig = {
          StartLimitBurst = mkDefault sCfg.systemdDefaults.startLimitBurst;
          StartLimitIntervalSec = mkDefault sCfg.systemdDefaults.startLimitIntervalSec;
        };
      });

  notifyPolicy = svc:
    lib.genAttrs (map stripService svc.health.notifyUnits) (_: {
      onFailure = ["${failureTemplate}@%n.service"];
      # Oneshots retried via Restart= (e.g. waiting for the network) alert only
      # once their retries are exhausted.
      serviceConfig.RestartMode = mkDefault "direct";
    });
in {
  config = mkIf (cfg.enable && sCfg.enable) {
    assertions =
      [
        {
          assertion = !cycle;
          message = "server.services.*.health.dependsOn contains a dependency cycle.";
        }
      ]
      ++ lib.concatLists (lib.mapAttrsToList (key: svc: (map (dep: {
            assertion = supervised ? ${dep} && supervised.${dep}.health.units != [];
            message = "server.services.${key}.health.dependsOn: '${dep}' is not a supervised service (it needs health.units).";
          })
          svc.health.dependsOn))
        supervised)
      ++ map (u: {
        assertion = config.systemd.services ? ${stripService u};
        message = "server supervisor: unit '${u}' is referenced by a health definition but no such systemd service is defined.";
      })
      allUnitRefs
      ++ probeAssertions;

    systemd.tmpfiles.rules = ["d ${runtimeDir} 0755 root root -"];

    environment.systemPackages = mkIf sCfg.cli.enable [supervisorBin];

    systemd.services = lib.mkMerge (
      [
        {
          server-supervisor = {
            description = "Server liveness supervision pass";
            onFailure = ["${failureTemplate}@%n.service"];
            # Timer-driven oneshot; manual `systemctl start` bursts must never lock it out
            unitConfig.StartLimitIntervalSec = 0;
            after = ["network.target"];
            # Never let a stuck probe block the next pass indefinitely
            serviceConfig =
              {
                Type = "oneshot";
                ExecStart = "${lib.getExe supervisorBin} run";
                TimeoutStartSec = "5min";
                Nice = 5;
              }
              // supervisorHardening;
          };

          "${failureTemplate}@" = {
            description = "Server supervisor failure hook for %i";
            # Never drop a failure event because of the hook's own rate limit
            unitConfig.StartLimitIntervalSec = 0;
            serviceConfig =
              {
                Type = "oneshot";
                ExecStart = "${lib.getExe supervisorBin} unit-failed %i";
                TimeoutStartSec = "3min";
              }
              // supervisorHardening;
          };
        }
      ]
      ++ map unitPolicy (builtins.attrValues supervised)
      ++ map notifyPolicy (builtins.attrValues supervised)
    );

    systemd.timers.server-supervisor = {
      description = "Periodic server liveness supervision";
      wantedBy = ["timers.target"];
      timerConfig = {
        OnBootSec = "3min";
        OnUnitInactiveSec = "${toString sCfg.intervalSec}s";
        AccuracySec = "5s";
        RandomizedDelaySec = "5s";
      };
    };

    server.checks.supervisor = mkIf sCfg.cli.enable {
      enable = true;
      order = 5;
      label = "supervisor check";
      command = ["server-supervisor" "check"];
    };
  };
}
