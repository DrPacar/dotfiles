{lib, ...}: let
  inherit (lib) mkEnableOption mkOption types;
in {
  options.server.caddy = {
    enable = mkOption {
      type = types.bool;
      default = true;
      description = "Enable Caddy reverse proxy, automated ACME wildcard/Tailscale TLS, security headers, and compression.";
    };

    acmeEmail = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "Contact email address used for ACME / Let's Encrypt certificate registration when server.domain is configured.";
    };

    extraLocalHosts = mkOption {
      type = types.listOf types.str;
      default = [];
      description = "Additional local IP/host aliases served by the plaintext dashboard virtual host (LAN/Tailscale IPs from AdGuard are included automatically).";
    };

    protocols = mkOption {
      type = types.listOf types.str;
      default = ["h1" "h2"];
      description = "HTTP protocol versions enabled in Caddy's global servers block.";
    };

    compression = mkOption {
      type = types.bool;
      default = true;
      description = "Enable automatic HTTP response compression (zstd and gzip) for eligible MIME types.";
    };

    securityHeaders = mkOption {
      type = types.bool;
      default = true;
      description = "Strip the Server banner and add safe default security headers (X-Content-Type-Options, Referrer-Policy, and HSTS on HTTPS).";
    };

    timeouts = {
      readHeader = mkOption {
        type = types.str;
        default = "15s";
        description = "Maximum duration Caddy waits to read incoming request headers.";
      };

      idle = mkOption {
        type = types.str;
        default = "5m";
        description = "Maximum idle keepalive connection duration before closing.";
      };
    };

    logging = {
      level = mkOption {
        type = types.str;
        default = "ERROR";
        description = "Global Caddy default log level.";
      };

      rollSize = mkOption {
        type = types.str;
        default = "10MiB";
        description = "Maximum access log file size before rotation per virtual host.";
      };

      rollKeep = mkOption {
        type = types.ints.positive;
        default = 2;
        description = "Number of rotated access log archives retained per virtual host.";
      };

      rollKeepFor = mkOption {
        type = types.str;
        default = "336h";
        description = "Maximum retention duration for rotated access log files per virtual host.";
      };
    };

    resources = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enforce systemd cgroup CPU, I/O, memory, and file-descriptor limits on caddy.service.";
      };

      cpuWeight = mkOption {
        type = types.ints.between 1 10000;
        default = 100;
        description = "Systemd CPUWeight for caddy.service.";
      };

      ioWeight = mkOption {
        type = types.ints.between 1 10000;
        default = 90;
        description = "Systemd IOWeight for caddy.service.";
      };

      memoryHigh = mkOption {
        type = types.str;
        default = "384M";
        description = "Systemd MemoryHigh throttle threshold for caddy.service.";
      };

      memoryMax = mkOption {
        type = types.str;
        default = "768M";
        description = "Systemd MemoryMax hard ceiling for caddy.service.";
      };

      limitNoFile = mkOption {
        type = types.ints.positive;
        default = 65536;
        description = "Maximum open file descriptors (LimitNOFILE) for caddy.service.";
      };
    };

    cli.enable = mkEnableOption "caddy-ctl CLI helper for status, health checks, vhosts, certs, and logs" // {default = true;};

    watchdog = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable periodic Caddy Admin API and dashboard HTTP probes with automatic recovery and alerts.";
      };

      interval = mkOption {
        type = types.str;
        default = "3m";
        description = "Interval between Caddy watchdog checks.";
      };

      failureThreshold = mkOption {
        type = types.ints.positive;
        default = 3;
        description = "Consecutive failed probes before caddy.service is restarted.";
      };
    };

    notifications = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Send failure and recovery notifications via server.notify when enabled.";
      };

      handler = mkOption {
        type = types.nullOr (types.either types.str types.package);
        default = null;
        description = "Optional custom notification command accepting '<message>' '<tag>'.";
      };
    };
  };
}
