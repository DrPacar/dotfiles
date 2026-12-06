{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf optional optionals optionalAttrs;
  inherit (import ../_lib.nix) mkHardenedServiceConfig;
  cfg = config.server;
  bzCfg = cfg.beszel;
  bz = import ./_lib.nix {inherit config lib pkgs;};

  syncConfigFile = pkgs.writeText "beszel-sync-config.json" (builtins.toJSON bz.syncPayload);
  notifyEnabled = cfg.notify.enable or false;
in {
  config = mkIf (cfg.enable && bzCfg.enable) {
    sops.secrets.ntfy_publish_token = mkIf (bzCfg.notifications.ntfy.enable && notifyEnabled && (cfg.notify.auth.enable or false) && (cfg.notify.auth.manageSecret or true)) {
      restartUnits = ["beszel-sync.service"];
    };
    assertions = [
      {
        assertion = !bz.agentEnabled || bzCfg.port != bzCfg.agent.port;
        message = "server.beszel: 'port' and 'agent.port' cannot use the same TCP port.";
      }
    ];

    # 1. Beszel Hub (Web dashboard & PocketBase metrics database)
    systemd.services.beszel-hub = {
      description = "Beszel Hub - Server Resource Monitoring Dashboard";
      after = ["network.target"];
      wantedBy = ["multi-user.target"];

      serviceConfig =
        {
          # exec: the sandboxed beszel-sync needs the StateDirectory to exist
          Type = "exec";
          ExecStart = "${pkgs.beszel}/bin/beszel-hub serve --http 127.0.0.1:${toString bzCfg.port} --dir /var/lib/beszel-hub";
          Restart = "on-failure";
          RestartSec = 5;
          StateDirectory = "beszel-hub";
          DynamicUser = true;
          UMask = "0077";
          MemoryHigh = "256M";
          MemoryMax = "512M";
        }
        // mkHardenedServiceConfig {
          inherit lib;
          capabilities = [];
        };
    };

    # 2. Beszel Agent (Local metrics, SMART, systemd & Intel iGPU collector)
    systemd.services.beszel-agent = mkIf bz.agentEnabled {
      description = "Beszel Agent - Hardware & System Metrics Collector";
      after = ["network.target"];
      wantedBy = ["multi-user.target"];
      path =
        (with pkgs; [smartmontools])
        ++ optional bzCfg.agent.intelGpu.enable pkgs.intel-gpu-tools;

      environment =
        {
          PORT = toString bzCfg.agent.port;
        }
        // optionalAttrs (bzCfg.agent.key != null) {
          KEY = bzCfg.agent.key;
        }
        // optionalAttrs (bzCfg.agent.keyFile != null) {
          KEY_FILE = toString bzCfg.agent.keyFile;
        }
        // optionalAttrs (bzCfg.agent.extraFilesystems != []) {
          EXTRA_FILESYSTEMS = lib.concatStringsSep "," bzCfg.agent.extraFilesystems;
        }
        // optionalAttrs (bzCfg.agent.memCalc != null) {
          MEM_CALC = bzCfg.agent.memCalc;
        };

      serviceConfig = {
        Type = "simple";
        ExecStart = "${pkgs.beszel}/bin/beszel-agent";
        Restart = "on-failure";
        RestartSec = 5;
        StateDirectory = "beszel-agent";
        MemoryHigh = "128M";
        MemoryMax = "256M";
        # Stays root (SMART ioctls, GPU perf counters, systemd D-Bus); only the
        # filesystem and kernel-facing surface is locked down.
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ProtectHome = "read-only";
        ProtectKernelModules = true;
        ProtectKernelLogs = true;
        ProtectClock = true;
        ProtectHostname = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        LockPersonality = true;
        SystemCallArchitectures = "native";
        RestrictAddressFamilies = ["AF_UNIX" "AF_INET" "AF_INET6" "AF_NETLINK"];
        EnvironmentFile = mkIf (bzCfg.agent.environmentFile != null) bzCfg.agent.environmentFile;
      };
    };

    # 3. Declarative Hub Settings, ntfy Webhook & Baseline Alerts Sync
    systemd.services.beszel-sync = mkIf (bzCfg.notifications.ntfy.enable || bzCfg.alerts.enable) {
      description = "Synchronize Beszel Hub settings, ntfy webhook, and baseline alerts";
      after =
        ["beszel-hub.service"]
        ++ optional bz.agentEnabled "beszel-agent.service"
        ++ optional notifyEnabled "ntfy-sh.service";
      wants =
        ["beszel-hub.service"]
        ++ optionals notifyEnabled ["ntfy-sh.service"];
      wantedBy = ["multi-user.target"];
      restartTriggers = [
        syncConfigFile
        ./scripts/beszel-sync.py
      ];

      serviceConfig =
        {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = pkgs.writeShellScript "beszel-sync" ''
            set -euo pipefail
            exec ${pkgs.python3}/bin/python3 ${./scripts/beszel-sync.py} \
              --config ${syncConfigFile} \
              --systemctl ${pkgs.systemd}/bin/systemctl
          '';
        }
        // mkHardenedServiceConfig {
          inherit lib;
          # Root edits the DynamicUser-owned PocketBase DB, then restarts the hub
          writablePaths = ["/var/lib/private/beszel-hub"];
          capabilities = ["CAP_CHOWN" "CAP_DAC_OVERRIDE" "CAP_DAC_READ_SEARCH" "CAP_FOWNER"];
        };
    };

    server.backup = {
      paths = ["/var/lib/private/beszel-hub/id_ed25519"];
      sqlite = [
        {
          path = "/var/lib/private/beszel-hub/data.db";
          destName = "beszel.sqlite3";
        }
      ];
    };

    server.services.beszel = {
      name = "Beszel";
      inherit (bzCfg) port;
      inherit (bzCfg) subdomain;
      aliases = ["system"];
      proxy.enable = true;
      dashboard = {
        enable = true;
        order = 20;
        category = "Monitoring & Status";
        desc = "Ressourcen-Telemetrie für CPU, Arbeitsspeicher, NVMe-I/O, Netzwerkdurchsatz und Systemd-Dienste.";
        color = "#f59e0b";
        icon = ''<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><rect x="4" y="4" width="16" height="16" rx="2"/><rect x="9" y="9" width="6" height="6"/><line x1="9" y1="1" x2="9" y2="4"/><line x1="15" y1="1" x2="15" y2="4"/><line x1="9" y1="20" x2="9" y2="23"/><line x1="15" y1="20" x2="15" y2="23"/><line x1="20" y1="9" x2="23" y2="9"/><line x1="20" y1="14" x2="23" y2="14"/><line x1="1" y1="9" x2="4" y2="9"/><line x1="1" y1="14" x2="4" y2="14"/></svg>'';
      };
      monitors = [
        {
          name = "Beszel";
          type = "http";
          path = "/api/health";
          group = "Server & Cloud";
          order = 120;
        }
      ];
      check = {
        enable = bzCfg.cli.enable;
        order = 80;
        label = "beszel check";
        command = ["beszel-ctl" "check"];
        needsRoot = true;
      };
      health = {
        units = ["beszel-hub.service"] ++ optional bz.agentEnabled "beszel-agent.service";
        notifyUnits = optional (bzCfg.notifications.ntfy.enable || bzCfg.alerts.enable) "beszel-sync.service";
      };
    };
  };
}
