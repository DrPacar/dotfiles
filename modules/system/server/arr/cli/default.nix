{
  config,
  pkgs,
  lib,
  ...
}: let
  inherit (lib) mkIf;
  cfg = config.server.arr;

  arrConfigJson = pkgs.writeText "arr-config.json" (builtins.toJSON {
    domain = cfg.domain;
    dataDir = cfg.dataDir;
    tailscaleDomain = cfg.tailscaleDomain;
    paths = cfg.paths;
    resources = {
      enable = cfg.resources.enable;
      cpuWeight = cfg.resources.cpuWeight;
      ioWeight = cfg.resources.ioWeight;
      memoryHigh = cfg.resources.memoryHigh;
      memoryMax = cfg.resources.memoryMax;
    };
    backup = {
      enable = cfg.backup.enable;
      destDir = cfg.backup.destDir;
      calendar = cfg.backup.calendar;
      retentionDays = cfg.backup.retentionDays;
    };
    transcodingTempPath =
      if cfg.jellyfin.enable
      then cfg.jellyfin.transcodingTempPath
      else null;
    localAddress = cfg.network.localAddress;
    services = {
      jellyfin = {
        enable = cfg.jellyfin.enable;
        port = cfg.jellyfin.port;
        subdomain = cfg.jellyfin.subdomain;
        unit = "jellyfin.service";
      };
      qbittorrent = {
        enable = cfg.qbittorrent.enable;
        port = cfg.qbittorrent.webuiPort;
        subdomain = cfg.qbittorrent.subdomain;
        unit = "qbittorrent.service";
      };
      radarr = {
        enable = cfg.radarr.enable;
        port = cfg.radarr.port;
        subdomain = cfg.radarr.subdomain;
        unit = "radarr.service";
      };
      sonarr = {
        enable = cfg.sonarr.enable;
        port = cfg.sonarr.port;
        subdomain = cfg.sonarr.subdomain;
        unit = "sonarr.service";
      };
      prowlarr = {
        enable = cfg.prowlarr.enable;
        port = cfg.prowlarr.port;
        subdomain = cfg.prowlarr.subdomain;
        unit = "prowlarr.service";
      };
      bazarr = {
        enable = cfg.bazarr.enable;
        port = cfg.bazarr.port;
        subdomain = cfg.bazarr.subdomain;
        unit = "bazarr.service";
      };
      seerr = {
        enable = cfg.seerr.enable;
        port = cfg.seerr.port;
        subdomain = cfg.seerr.subdomain;
        unit = "seerr.service";
      };
      flaresolverr = {
        enable = cfg.flaresolverr.enable;
        port = cfg.flaresolverr.port;
        subdomain =
          if cfg.flaresolverr.expose
          then cfg.flaresolverr.subdomain
          else null;
        unit = "flaresolverr.service";
      };
      recyclarr = {
        enable = cfg.recyclarr.enable && (cfg.radarr.enable || cfg.sonarr.enable);
        unit = "recyclarr.service";
      };
      vpn = {
        enable = cfg.vpn.enable;
        portForwarding = cfg.vpn.portForwarding.enable;
        watchdogEnabled = cfg.vpn.watchdog.enable;
        directPhysicalEgress = cfg.vpn.directPhysicalEgress;
        fwmark = cfg.vpn.fwmark;
        namespace = cfg.vpn.namespace;
        iface = "${cfg.vpn.namespace}0";
        unit = "${cfg.vpn.namespace}.service";
        watchdogUnit = "${cfg.vpn.namespace}-watchdog.timer";
        proxyUnit = "qbittorrent-webui-proxy.service";
        forwarderUnit = "protonvpn-port-forward.service";
        portStateFile = "/run/protonvpn-port-forward/port";
      };
    };
  });

  pythonEnv = pkgs.python3.withPackages (ps: [
    ps.rich
  ]);

  arrStatusPkg = pkgs.writeShellApplication {
    name = "arr-status";
    runtimeInputs = [
      pythonEnv
      pkgs.systemd
      pkgs.coreutils
    ];
    text = ''
      exec python3 ${./scripts/arr-status.py} --config "${arrConfigJson}" "$@"
    '';
  };

  # Multi-tool CLI dispatcher
  arrCliPkg = pkgs.writeShellApplication {
    name = "arr";
    runtimeInputs = [
      arrStatusPkg
      pkgs.systemd
    ];
    text = ''
      case "''${1:-status}" in
        status)
          shift || true
          exec arr-status "$@"
          ;;
        check)
          shift || true
          if [[ "''${1:-}" == "--services" ]]; then
            exec arr-status --check
          fi
          rc=0
          arr-status --check || rc=1
          ${
        if cfg.vpn.enable
        then ''
          echo ""
          arr-vpn check || rc=1
        ''
        else ""
      }
          ${
        if cfg.qbittorrent.enable
        then ''
          echo ""
          arr-qbit check || rc=1
        ''
        else ""
      }
          exit "$rc"
          ;;
        backup)
          ${
        if cfg.backup.enable
        then ''
          echo "Triggering arr-backup.service..."
          exec systemctl start arr-backup.service
        ''
        else ''
          echo "Error: arr.backup is disabled in your NixOS configuration."
          echo "Enable arr.backup.enable = true to use automated backups."
          exit 1
        ''
      }
          ;;
        logs)
          shift || true
          svc="''${1:-sonarr}"
          svc="''${svc%.service}"
          case "$svc" in
            jellyseerr) svc="seerr" ;;
            qbit) svc="qbittorrent" ;;
            indexer) svc="prowlarr" ;;
            subtitles) svc="bazarr" ;;
            vpn) svc="${cfg.vpn.namespace}" ;;
            proxy) svc="qbittorrent-webui-proxy" ;;
            forwarder|natpmp) svc="protonvpn-port-forward" ;;
            cleaner|stalled) svc="arr-stalled-cleaner" ;;
          esac
          exec journalctl -u "''${svc}.service" -f
          ;;
        restart)
          shift || true
          if [[ -z "''${1:-}" ]]; then
            echo "Usage: arr restart <service-name>"
            exit 1
          fi
          svc="''${1%.service}"
          case "$svc" in
            jellyseerr) svc="seerr" ;;
            qbit) svc="qbittorrent" ;;
            indexer) svc="prowlarr" ;;
            subtitles) svc="bazarr" ;;
            vpn) svc="${cfg.vpn.namespace}" ;;
            proxy) svc="qbittorrent-webui-proxy" ;;
            forwarder|natpmp) svc="protonvpn-port-forward" ;;
          esac
          exec systemctl restart "''${svc}.service"
          ;;
        vpn)
          shift || true
          ${
        if cfg.vpn.enable
        then ''
          exec arr-vpn "$@"
        ''
        else ''
          echo "Error: arr.vpn is disabled in your NixOS configuration."
          exit 1
        ''
      }
          ;;
        qbit)
          shift || true
          ${
        if cfg.qbittorrent.enable
        then ''
          exec arr-qbit "$@"
        ''
        else ''
          echo "Error: arr.qbittorrent is disabled in your NixOS configuration."
          exit 1
        ''
      }
          ;;
        help|--help|-h)
          echo "Arr Stack Management CLI"
          echo ""
          echo "Usage: arr [command]"
          echo ""
          echo "Commands:"
          echo "  status         Display comprehensive stack status (default, aliases: arr-status)"
          echo "  status -w      Continuously watch stack status"
          echo "  status --json  Output raw JSON for scripts/monitoring"
          echo "  check          Run full diagnostics (services, HTTP endpoints, VPN & qBittorrent)"
          echo "  vpn [status|check]"
          echo "                 Inspect BitTorrent VPN namespace, fwmark routing, DNS, and NAT-PMP"
          echo "  qbit [status|check]"
          echo "                 Inspect qBittorrent runtime health, API tuning, queue, and storage"
          echo "  backup         Trigger on-demand backup via arr-backup.service"
          echo "  logs <svc>     Follow journal logs for a service (e.g., arr logs sonarr)"
          echo "  restart <svc>  Restart a service (e.g., arr restart radarr)"
          ;;
        *)
          exec arr-status "$@"
          ;;
      esac
    '';
  };
in {
  config = mkIf (cfg.enable && cfg.cli.enable) {
    environment.systemPackages = [
      arrStatusPkg
      arrCliPkg
    ];

    server.checks.arr-services = {
      enable = true;
      order = 40;
      label = "arr services";
      command = ["arr" "check" "--services"];
    };
  };
}
