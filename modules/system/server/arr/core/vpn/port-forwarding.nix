{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf;
  cfg = config.server.arr;
  vpn = import ./_lib.nix {inherit config lib;};

  portForwardScript = pkgs.writeShellApplication {
    name = "protonvpn-port-forward";
    runtimeInputs = with pkgs; [
      python3
      libnatpmp
      curl
      iptables
      coreutils
      gnugrep
      gawk
      iproute2
    ];
    text = builtins.readFile ./scripts/protonvpn-port-forward.sh;
  };
in {
  config = mkIf (cfg.enable && cfg.vpn.enable && cfg.vpn.portForwarding.enable && cfg.qbittorrent.enable) (let
    namespaceAddress = config.vpnNamespaces.${vpn.ns}.namespaceAddress;
  in {
    systemd.services.protonvpn-port-forward = {
      description = "ProtonVPN NAT-PMP dynamic port forwarder for qBittorrent";
      after = [
        "${vpn.ns}.service"
        "qbittorrent.service"
      ];
      bindsTo = [
        "${vpn.ns}.service"
        "qbittorrent.service"
      ];
      wantedBy = ["multi-user.target"];

      environment = {
        NAMESPACE = vpn.ns;
        WG_IFACE = vpn.iface;
        WEBUI_HOST = namespaceAddress;
        WEBUI_PORT = toString cfg.qbittorrent.webuiPort;
        WEBUI_USER = cfg.qbittorrent.username;
        PASS_FILE =
          if cfg.adminPasswordFile != null
          then toString cfg.adminPasswordFile
          else "";
        GATEWAY =
          if cfg.vpn.portForwarding.gateway != null
          then cfg.vpn.portForwarding.gateway
          else "";
        LEASE_DURATION = toString cfg.vpn.portForwarding.leaseDuration;
        REFRESH_INTERVAL = toString cfg.vpn.portForwarding.refreshInterval;
        MAX_CONNECTIONS = toString cfg.qbittorrent.maxConnections;
        MAX_CONNECTIONS_PER_TORRENT = toString cfg.qbittorrent.maxConnectionsPerTorrent;
        MAX_UPLOADS = toString cfg.qbittorrent.maxUploads;
        MAX_UPLOADS_PER_TORRENT = toString cfg.qbittorrent.maxUploadsPerTorrent;
        MAX_ACTIVE_DOWNLOADS = toString cfg.qbittorrent.maxActiveDownloads;
        MAX_ACTIVE_TORRENTS = toString cfg.qbittorrent.maxActiveTorrents;
        DL_LIMIT_KIB = toString cfg.qbittorrent.downloadRateLimitKiB;
        UP_LIMIT_KIB = toString cfg.qbittorrent.uploadRateLimitKiB;
        CONNECTION_SPEED = toString cfg.qbittorrent.connectionSpeed;
        SOCKET_BACKLOG_SIZE = toString cfg.qbittorrent.socketBacklogSize;
        HASHING_THREADS = toString cfg.qbittorrent.hashingThreads;
        SAVE_RESUME_DATA_INTERVAL = toString cfg.qbittorrent.saveResumeDataInterval;
        ANNOUNCE_TO_ALL_TRACKERS = lib.boolToString cfg.qbittorrent.announceToAllTrackers;
        PIECE_EXTENT_AFFINITY = lib.boolToString cfg.qbittorrent.pieceExtentAffinity;
        COALESCE_READ_WRITE = lib.boolToString cfg.qbittorrent.coalesceReadWrite;
        PORT_STATE_FILE = vpn.commonEnv.PORT_STATE_FILE;
        NATPMP_FAIL_FILE = vpn.commonEnv.NATPMP_FAIL_FILE;
      };

      serviceConfig = {
        Type = "simple";
        Restart = "always";
        RestartSec = "5s";
        TimeoutStopSec = "5s";
        NetworkNamespacePath = "/run/netns/${vpn.ns}";
        # Isolate /run/systemd/resolve so host systemd-resolved updates cannot
        # replace the namespace resolv.conf bind mount underneath the service.
        TemporaryFileSystem = mkIf vpn.resolvedEnabled ["/run/systemd/resolve:ro"];
        BindReadOnlyPaths = ["/etc/netns/${vpn.ns}/resolv.conf:/etc/resolv.conf:norbind"];
        RuntimeDirectory = "protonvpn-port-forward";
        RuntimeDirectoryMode = "0755";
        User = "root";
        PrivateTmp = true;
        ProtectHome = true;
        NoNewPrivileges = true;
        ProtectKernelModules = true;
        ProtectKernelLogs = true;
        ProtectClock = true;
        ProtectHostname = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        LockPersonality = true;
        SystemCallArchitectures = "native";
        MemoryHigh = "64M";
        MemoryMax = "128M";
        ExecStart = "${portForwardScript}/bin/protonvpn-port-forward";
      };
    };
  });
}
