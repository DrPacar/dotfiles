{
  config,
  lib,
  ...
}: let
  inherit (lib) mkEnableOption mkOption types;
  serverCfg = config.server;

  monitorSubmodule = types.submodule {
    options = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable Uptime Kuma auto-discovery for this monitor entry.";
      };

      name = mkOption {
        type = types.str;
        description = "Display name of the monitor in Uptime Kuma.";
      };

      order = mkOption {
        type = types.int;
        default = 500;
        description = "Sort order when synchronizing monitors to Uptime Kuma.";
      };

      type = mkOption {
        type = types.enum ["http" "port" "dns" "ping"];
        default = "http";
        description = "Uptime Kuma monitor check type.";
      };

      path = mkOption {
        type = types.str;
        default = "/";
        description = "HTTP path appended to http://127.0.0.1:<port> when monitor url is null.";
      };

      url = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Explicit monitor target URL (overrides automatic http://127.0.0.1:<port><path> resolution).";
      };

      hostname = mkOption {
        type = types.str;
        default = "127.0.0.1";
        description = "Target hostname/IP for port, dns, or ping monitors.";
      };

      port = mkOption {
        type = types.nullOr types.port;
        default = null;
        description = "Target TCP port for port monitors (defaults to the service's port when null).";
      };

      dnsResolveServer = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "DNS resolver IP for dns monitors.";
      };

      dnsResolveType = mkOption {
        type = types.str;
        default = "A";
        description = "DNS record type for dns monitors.";
      };

      interval = mkOption {
        type = types.ints.positive;
        default = 60;
        description = "Check interval in seconds.";
      };

      retryInterval = mkOption {
        type = types.ints.positive;
        default = 60;
        description = "Retry interval in seconds after failure.";
      };

      maxRetries = mkOption {
        type = types.ints.positive;
        default = 2;
        description = "Consecutive failures before marking the monitor down.";
      };

      group = mkOption {
        type = types.str;
        default = "Server & Cloud";
        description = "Uptime Kuma status page group name.";
      };
    };
  };

  checkSubmodule = {defaultLabel ? "check"}:
    types.submodule {
      options = {
        enable = mkOption {
          type = types.bool;
          default = false;
          description = "Register this check for unified execution via server-check.";
        };

        label = mkOption {
          type = types.str;
          default = defaultLabel;
          description = "Short suite label shown in server-check output.";
        };

        command = mkOption {
          type = types.listOf types.str;
          default = [];
          description = "Command argv executed when running this health check.";
        };

        order = mkOption {
          type = types.int;
          default = 500;
          description = "Execution order inside server-check.";
        };

        needsRoot = mkOption {
          type = types.bool;
          default = false;
          description = "Prefix command with sudo when available and not already running as root.";
        };

        requireRoot = mkOption {
          type = types.bool;
          default = false;
          description = "Skip check when neither running as root nor with passwordless sudo.";
        };
      };
    };
in {
  options.server = {
    services = mkOption {
      type = types.attrsOf (types.submodule ({name, ...}: {
        options = {
          enable = mkOption {
            type = types.bool;
            default = true;
            description = "Whether this service entry is active in the server service registry.";
          };

          serviceKey = mkOption {
            type = types.str;
            default = name;
            description = "Stable unique identifier for this service (defaults to the attribute name).";
          };

          name = mkOption {
            type = types.str;
            default = name;
            description = "Human-readable display name of the service.";
          };

          port = mkOption {
            type = types.nullOr types.port;
            default = null;
            description = "Primary local TCP/HTTP port listened on by this service.";
          };

          subdomain = mkOption {
            type = types.nullOr types.str;
            default = null;
            description = "Primary subdomain used by Caddy reverse proxy and dashboard links.";
          };

          aliases = mkOption {
            type = types.listOf types.str;
            default = [];
            description = "Additional subdomain aliases served by Caddy and added to local hosts entries.";
          };

          domain = mkOption {
            type = types.nullOr types.str;
            default = serverCfg.domain;
            description = "Base domain for this service (defaults to server.domain).";
          };

          proxy = {
            enable = mkEnableOption "automatic Caddy reverse proxy virtual hosts for this service";
          };

          dashboard = {
            enable = mkEnableOption "automatic dashboard card, local hosts entry, and health telemetry for this service";

            order = mkOption {
              type = types.int;
              default = 500;
              description = "Display order on the server dashboard.";
            };

            category = mkOption {
              type = types.str;
              default = "Sonstige";
              description = "Category label rendered on the dashboard service card.";
            };

            desc = mkOption {
              type = types.str;
              default = "";
              description = "Short German description rendered on the dashboard card.";
            };

            color = mkOption {
              type = types.str;
              default = "#89b4fa";
              description = "Accent CSS color for the dashboard card icon and border.";
            };

            icon = mkOption {
              type = types.str;
              default = ''<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><circle cx="12" cy="12" r="9"/><path d="M9 12h6"/><path d="M12 9v6"/></svg>'';
              description = "Inline SVG icon rendered on the dashboard card.";
            };
          };

          monitors = mkOption {
            type = types.listOf monitorSubmodule;
            default = [];
            description = "Health monitor definitions synchronized into Uptime Kuma when autoDiscover is enabled.";
          };

          check = mkOption {
            type = checkSubmodule {defaultLabel = "${name} check";};
            default = {};
            description = "Optional subsystem health check registered automatically into server.checks.";
          };
        };
      }));
      default = {};
      description = "Self-registration map of server services consumed by Caddy, Dashboard, Uptime Kuma, and server-check.";
    };

    checks = mkOption {
      type = types.attrsOf (checkSubmodule {});
      default = {};
      description = "Registered health-check commands executed sequentially by 'server-check'.";
    };

    infraChecks = mkOption {
      type = types.listOf (types.submodule {
        options = {
          key = mkOption {type = types.str;};
          label = mkOption {type = types.str;};
          type = mkOption {type = types.enum ["tcp" "iface"];};
          port = mkOption {
            type = types.nullOr types.port;
            default = null;
          };
          iface = mkOption {
            type = types.nullOr types.str;
            default = null;
          };
          order = mkOption {
            type = types.int;
            default = 500;
          };
        };
      });
      default = [];
      description = "Registered infrastructure status pills consumed by the server dashboard API.";
    };

    storagePaths = mkOption {
      type = types.listOf types.str;
      default = [];
      description = "Registered filesystem paths monitored by dashboard storage telemetry and server-check.";
    };
  };

  config = lib.mkIf serverCfg.enable {
    server.checks =
      lib.mapAttrs' (
        key: svc:
          lib.nameValuePair "service-${key}" {
            inherit (svc.check) label command order needsRoot requireRoot;
            enable = svc.enable && svc.check.enable && svc.check.command != [];
          }
      )
      serverCfg.services;
  };
}
