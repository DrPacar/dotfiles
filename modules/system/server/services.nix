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

  unitNameType = types.strMatching "[a-zA-Z0-9:_.@\\\\-]+\\.service";

  probeSubmodule = types.submodule {
    options = {
      name = mkOption {
        type = types.str;
        description = "Short probe label used in alerts and `server-supervisor status`.";
      };

      type = mkOption {
        type = types.enum ["http" "tcp" "dns" "command"];
        default = "http";
        description = "Probe kind: HTTP request, TCP connect, DNS A/AAAA query, or command exit status.";
      };

      url = mkOption {
        type = types.nullOr types.str;
        default = null;
        example = "http://127.0.0.1:8080/health";
        description = "Target URL for http probes.";
      };

      method = mkOption {
        type = types.enum ["GET" "HEAD"];
        default = "GET";
        description = "HTTP method for http probes.";
      };

      expectStatus = mkOption {
        type = types.listOf types.ints.positive;
        default = [];
        example = [200 302];
        description = "Accepted HTTP status codes (empty accepts any 2xx/3xx after redirects).";
      };

      expectBody = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Substring that must appear in the (first 64 KiB of the) HTTP response body.";
      };

      followRedirects = mkOption {
        type = types.bool;
        default = true;
        description = "Follow HTTP redirects before evaluating status and body.";
      };

      host = mkOption {
        type = types.str;
        default = "127.0.0.1";
        description = "Target host for tcp and dns probes.";
      };

      port = mkOption {
        type = types.nullOr types.port;
        default = null;
        description = "Target port for tcp probes (required) and dns probes (defaults to 53).";
      };

      query = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Name resolved by dns probes; must yield a NOERROR answer with at least one record.";
      };

      queryType = mkOption {
        type = types.enum ["A" "AAAA"];
        default = "A";
        description = "Record type requested by dns probes.";
      };

      command = mkOption {
        type = types.listOf types.str;
        default = [];
        description = "Argv executed as root for command probes; exit status 0 means healthy.";
      };

      timeout = mkOption {
        type = types.ints.positive;
        default = 5;
        description = "Probe timeout in seconds.";
      };

      unit = mkOption {
        type = types.nullOr unitNameType;
        default = null;
        description = "Unit restarted when this probe keeps failing (defaults to the first entry of health.units). The probe only runs while this unit is active.";
      };

      requireActive = mkOption {
        type = types.listOf unitNameType;
        default = [];
        description = "Additional units that must be active for this probe to run (e.g. an upstream VPN tunnel).";
      };
    };
  };

  # Derive liveness probes from local Uptime Kuma monitor definitions so services
  # declare their health endpoints exactly once.
  monitorProbes = svc: let
    isLocalHost = h: builtins.elem h ["127.0.0.1" "localhost" "::1"];
    toProbe = m:
      if m.type == "http" && m.url == null && svc.port != null
      then [
        {
          inherit (m) name;
          type = "http";
          url = "http://127.0.0.1:${toString svc.port}${m.path}";
        }
      ]
      else if m.type == "port" && isLocalHost m.hostname && (m.port != null || svc.port != null)
      then [
        {
          inherit (m) name;
          type = "tcp";
          host = m.hostname;
          port =
            if m.port != null
            then m.port
            else svc.port;
        }
      ]
      else [];
  in
    lib.concatMap toProbe (builtins.filter (m: m.enable) svc.monitors);

  checkSubmodule = {
    defaultLabel ? "check",
  }:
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
      type = types.attrsOf (types.submodule ({
        name,
        config,
        ...
      }: {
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

          health = {
            units = mkOption {
              type = types.listOf unitNameType;
              default = [];
              example = ["caddy.service"];
              description = ''
                Long-running units supervised by server-supervisor: they receive systemd
                Restart=/StartLimit defaults and an OnFailure= alert hook, are revived with
                exponential backoff once they exhaust their start limit, and are the restart
                targets of failing liveness probes. An empty list disables supervision.
              '';
            };

            notifyUnits = mkOption {
              type = types.listOf unitNameType;
              default = [];
              example = ["immich-bootstrap.service"];
              description = "Oneshot/timer units that only raise a (deduplicated) alert when they fail, plus a recovery note once they succeed again.";
            };

            probes = mkOption {
              type = types.listOf probeSubmodule;
              default = monitorProbes config;
              defaultText = lib.literalMD "derived from local `http`/`port` entries in `monitors`";
              description = "Liveness probes. Defaults to the local HTTP/TCP Uptime Kuma monitors of this service.";
            };

            failureThreshold = mkOption {
              type = types.ints.positive;
              default = 3;
              description = "Consecutive failed supervision passes before the probe's unit is restarted.";
            };

            startGraceSec = mkOption {
              type = types.ints.unsigned;
              default = 120;
              description = "Seconds after a unit became active during which probe failures are not counted (slow starts, migrations).";
            };

            requireActive = mkOption {
              type = types.listOf unitNameType;
              default = [];
              description = "Units that must be active before any probe of this service runs (e.g. the VPN tunnel a client is confined to).";
            };

            dependsOn = mkOption {
              type = types.listOf types.str;
              default = [];
              example = ["postgresql"];
              description = "Keys of other services; while one of them is unhealthy this service is neither restarted nor alerted on.";
            };

            autoRestart = mkOption {
              type = types.bool;
              default = true;
              description = "Restart units on sustained probe failures and revive failed units (false = alert only).";
            };

            notifyBin = mkOption {
              type = types.nullOr types.str;
              default = null;
              internal = true;
              description = "Service-specific notification handler (from the module's own `notifications` options). null uses server.supervisor.notifications; an empty string suppresses alerts for this service.";
            };

            manageSystemd = mkOption {
              type = types.bool;
              default = true;
              description = "Apply the supervisor's systemd Restart=/RestartSteps/StartLimit defaults (with mkDefault priority) to health.units.";
            };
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
