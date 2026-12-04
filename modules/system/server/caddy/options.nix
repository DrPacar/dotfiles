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
  options.server.caddy = {
    enable = mkOption {
      type = types.bool;
      default = true;
      description = "Enable Caddy reverse proxy, automated ACME wildcard/Tailscale TLS, security headers, and compression.";
    };

    httpPort = mkOption {
      type = types.port;
      default = 80;
      description = "Public HTTP port on which Caddy listens for local aliases and HTTPS redirects.";
    };

    openFirewall = mkOption {
      type = types.bool;
      default = true;
      description = "Open HTTP (httpPort) and HTTPS (443, plus UDP 443 for h3) via server.firewall (interface/source scoping applies).";
    };

    acmeEmail = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "Contact email address used for ACME / Let's Encrypt certificate registration when server.domain is configured.";
    };

    acme = {
      dnsProvider = mkOption {
        type = types.str;
        default = "namedotcom";
        description = "Lego DNS-01 provider name used for automated wildcard ACME certificates.";
      };

      dnsResolver = mkOption {
        type = types.str;
        default = "1.1.1.1:53";
        description = "Recursive DNS resolver queried by ACME to verify DNS-01 TXT propagation.";
      };

      environmentFile = mkOption {
        type = types.nullOr types.path;
        default = config.sops.secrets.namecom_env.path or null;
        description = "Environment file containing DNS provider API credentials for ACME DNS-01.";
      };

      manageSecret = mkOption {
        type = types.bool;
        default = true;
        description = "Configure ownership/permissions on sops.secrets.namecom_env for the ACME user.";
      };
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

    resources = mkResourceOptions {
      inherit lib;
      serviceName = "caddy.service";
      cpuWeight = 100;
      ioWeight = 90;
      memoryHigh = "384M";
      memoryMax = "768M";
      extraOptions = {
        limitNoFile = mkOption {
          type = types.ints.positive;
          default = 65536;
          description = "Maximum open file descriptors (LimitNOFILE) for caddy.service.";
        };
      };
    };

    cli.enable = mkEnableOption "caddy-ctl CLI helper for status, health checks, vhosts, certs, and logs" // {default = true;};

    watchdog = mkWatchdogOptions {
      inherit lib;
      serviceName = "Caddy reverse proxy and Admin API";
    };

    notifications = mkNotificationOptions {
      inherit lib config;
      serviceName = "Caddy";
    };
  };
}
