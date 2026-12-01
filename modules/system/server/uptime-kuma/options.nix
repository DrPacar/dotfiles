{
  lib,
  config,
  ...
}: let
  inherit (lib) mkEnableOption mkOption types;
  cfg = config.server;
in {
  options.server.uptime-kuma = {
    enable = mkOption {
      type = types.bool;
      default = false;
      description = "Enable Uptime Kuma monitoring and status page service.";
    };

    port = mkOption {
      type = types.port;
      default = 3001;
      description = "Internal HTTP port on which Uptime Kuma listens.";
    };

    subdomain = mkOption {
      type = types.str;
      default = "status";
      description = "Subdomain for Uptime Kuma.";
    };

    autoDiscover = mkOption {
      type = types.bool;
      default = true;
      description = "Automatically generate and sync monitors for all active services running on the server.";
    };

    gatewayIp = mkOption {
      type = types.str;
      default = "192.168.0.1";
      description = "LAN Gateway (Router) IP to ping for network health check.";
    };

    defaultNetworkMonitors = mkOption {
      type = types.bool;
      default = true;
      description = "Include default gateway ping and Internet (Cloudflare) ping monitors.";
    };

    cleanupUntrackedMonitors = mkOption {
      type = types.bool;
      default = true;
      description = "Remove monitors in Uptime Kuma that are not declared in NixOS configuration.";
    };

    retentionDays = mkOption {
      type = types.ints.positive;
      default = 60;
      description = "Number of days of raw heartbeat history retained in SQLite (keepDataPeriodDays).";
    };

    trustProxy = mkOption {
      type = types.bool;
      default = true;
      description = "Trust X-Forwarded-* headers from the local reverse proxy.";
    };

    checkUpdate = mkOption {
      type = types.bool;
      default = false;
      description = "Enable Uptime Kuma upstream GitHub version update checks.";
    };

    notifications = {
      ntfy = {
        enable = mkOption {
          type = types.bool;
          default = cfg.notify.enable or false;
          description = "Automatically configure local Ntfy push notifications for all monitors.";
        };

        name = mkOption {
          type = types.str;
          default = "Haven Alerts";
          description = "Name of the notification provider in Uptime Kuma.";
        };

        serverUrl = mkOption {
          type = types.str;
          default = "http://127.0.0.1:${toString (cfg.notify.port or 2586)}";
          description = "URL of the Ntfy server.";
        };

        topic = mkOption {
          type = types.str;
          default = cfg.notify.alertTopic or "alerts";
          description = "Ntfy topic to send notifications to.";
        };

        priority = mkOption {
          type = types.int;
          default = 4;
          description = "Default Ntfy priority (1-5).";
        };

        priorityDown = mkOption {
          type = types.int;
          default = 5;
          description = "Ntfy priority when a service goes down (1-5).";
        };
      };

      watchdog = {
        enable = mkOption {
          type = types.bool;
          default = true;
          description = "Send failure and recovery alerts from the Uptime Kuma watchdog via server.notify.";
        };

        handler = mkOption {
          type = types.nullOr (types.either types.str types.package);
          default = null;
          description = "Optional custom notification command accepting '<message>' '<tag>'.";
        };
      };
    };

    statusPage = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Automatically provision default status page.";
      };

      slug = mkOption {
        type = types.str;
        default = "default";
        description = "Slug of the status page.";
      };

      title = mkOption {
        type = types.str;
        default = "${config.networking.hostName} Status";
        description = "Title of the status page.";
      };

      description = mkOption {
        type = types.str;
        default = "Live-Status aller Homelab-Dienste auf ${config.networking.hostName}";
        description = "Description text displayed on the status page.";
      };

      isEntryPage = mkOption {
        type = types.bool;
        default = true;
        description = "Set status page as default landing page on root URL (/ statusPage-default).";
      };

      groups = mkOption {
        type = types.listOf types.str;
        default = [
          "Medien & Streaming"
          "Server & Cloud"
          "Netzwerk & Infrastruktur"
        ];
        description = "Ordered categories on the status page.";
      };
    };

    extraMonitors = mkOption {
      type = types.listOf (types.attrsOf types.anything);
      default = [];
      example = [
        {
          name = "External Website";
          type = "http";
          url = "https://example.com";
          interval = 60;
          group = "Server & Cloud";
        }
      ];
      description = "Additional custom monitors declared directly in Nix.";
    };

    resources = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enforce systemd cgroup CPU, I/O, memory, and V8 heap limits on uptime-kuma.service.";
      };

      cpuWeight = mkOption {
        type = types.ints.between 1 10000;
        default = 50;
        description = "Systemd CPUWeight for uptime-kuma.service.";
      };

      ioWeight = mkOption {
        type = types.ints.between 1 10000;
        default = 50;
        description = "Systemd IOWeight for uptime-kuma.service.";
      };

      memoryHigh = mkOption {
        type = types.str;
        default = "384M";
        description = "Systemd MemoryHigh throttle threshold for uptime-kuma.service.";
      };

      memoryMax = mkOption {
        type = types.str;
        default = "512M";
        description = "Systemd MemoryMax hard ceiling for uptime-kuma.service.";
      };

      nodeMaxOldSpaceMb = mkOption {
        type = types.ints.positive;
        default = 384;
        description = "Node.js V8 --max-old-space-size limit in MiB.";
      };
    };

    cli.enable = mkEnableOption "uptime-kuma-ctl CLI helper for status, health checks, monitors, and sync" // {default = true;};

    watchdog = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable periodic Uptime Kuma HTTP probes with automatic recovery and alerts.";
      };

      interval = mkOption {
        type = types.str;
        default = "3m";
        description = "Interval between Uptime Kuma watchdog checks.";
      };

      failureThreshold = mkOption {
        type = types.ints.positive;
        default = 3;
        description = "Consecutive failed probes before uptime-kuma.service is restarted.";
      };
    };

    sync = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable automatic SQLite synchronization on service startup.";
      };
    };
  };
}
