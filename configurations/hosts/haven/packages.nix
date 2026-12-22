{
  config,
  lib,
  mod,
  ...
}: {
  imports = lib.concatMap mod [
    # shell & cli tools
    "base"

    # network & tailscale
    "network"

    # sops & age secrets
    "sops"

    # backup system
    "backup"

    # Central Server Infrastructure & Services
    "server"
  ];

  # Central Server Infrastructure & Services
  server = {
    enable = true;
    domain = "lukpac.dev";
    tailscaleDomain = "gute-court.ts.net";

    # Switch to the CI-tested deploy branch on its own (modules/system/server/auto-deploy.nix)
    autoDeploy.enable = true;

    # Ingress policy for DNS, HTTP(S), SSH and SMB: LAN + Tailnet only. Source
    # filtering keeps services private even with an accidental router port-forward
    # or once the ISP hands out global IPv6 prefixes on the LAN.
    firewall = {
      interfaces = ["eno1" "tailscale0"];
      allowedSources = {
        ipv4 = [
          "192.168.0.0/24" # LAN
          "100.64.0.0/10" # Tailscale CGNAT
        ];
        ipv6 = [
          "fe80::/10" # link-local
          "fd00::/8" # ULA (incl. Tailscale fd7a:115c:a1e0::/48)
        ];
      };
    };

    adguard = {
      enable = true;
      lanIp = "192.168.0.2";
      tailscaleIp = "100.64.0.1";
      routerIp = "192.168.0.1";
      rewrites = [
        {
          domain = "haven";
          lanAnswer = "192.168.0.2";
          tailscaleAnswer = "100.64.0.1";
        }
        {
          domain = "haven.local";
          lanAnswer = "192.168.0.2";
          tailscaleAnswer = "100.64.0.1";
        }
      ];
    };

    vaultwarden = {
      enable = true;
    };

    postgresql = {
      enable = true;
    };

    smartd = {
      enable = true;
    };

    caddy = {
      acmeEmail = "lukapacar06@gmail.com";
    };

    openssh = {
      enable = true;
      authorizedKeys = [
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAII9ahMh0Tcn58e2gANWRpyECO/zGO/At2tk7eD70KGxl luka@lighthouse"
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEK+FcUtXmUuiDkdlye5eDnlWipnPwzQmBFVGogWvUlM luka@raindrop"
      ];
    };

    samba = {
      enable = true;
      interfaces = ["lo" "eno1" "tailscale0"];
      hostsAllow = ["127." "192.168.0." "100.64.0.0/10"];
      wsddInterface = "eno1";
      # Login required (no guests), SMB3 encryption and signing mandatory
      users.luka.passwordFile = config.sops.secrets.smb_data_password.path;
      shares.data = {
        path = "/data";
        comment = "Data Storage";
        readOnly = false;
        validUsers = ["luka"];
        forceUser = "luka";
        forceGroup = "users";
      };
    };

    immich = {
      enable = true;
      admin = {
        enable = true;
        emailFile = config.sops.secrets.email.path;
        passwordFile = config.sops.secrets.services_password.path;
      };
    };

    paperless = {
      enable = true;
      consumptionDir = "/data/paperless-inbox";
      passwordFile = config.sops.secrets.services_password.path;
    };

    uptime-kuma = {
      enable = true;
      subdomain = "status";
      gatewayIp = "192.168.0.1";
      notifications.ntfy.name = "Haven Alerts";
    };

    beszel = {
      enable = true;
      subdomain = "system";
      agent = {
        enable = true;
        key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJFrzLbqGz43KlbxIRvAfN2RNebwFiUyeESCFToKXgLu";
      };
    };

    notify = {
      enable = true;
      subdomain = "notify";
      exemptHosts = [
        "127.0.0.1"
        "::1"
        "192.168.0.0/24"
        "100.64.0.0/10"
      ];
    };

    # iPhone push without the ntfy.sh upstream detour; mirrors the ntfy topics
    bark.enable = true;

    # Media automation stack (Arr Stack)
    arr = {
      enable = true;
      domain = "media.lukpac.dev";
      adminUser = "luka";
      dataDir = "/arr_data";
      mediaGid = 169;

      resources = {
        memoryHigh = "6G";
        memoryMax = "8G";
      };

      jellyfin = {
        hardwareAcceleration = "vaapi";
        device = "/dev/dri/renderD128";

        users.Gollum = {
          isAdmin = false;
          mutable = true;
          audioLanguage = "ger";
          subtitleLanguage = "ger";
          subtitleMode = "OnlyForced";
        };
      };

      qbittorrent = {
        downloadRateLimitKiB = 0; # Unlimited (utilize full line speed)
        uploadRateLimitKiB = 100; # Minimal upload to prevent download choking while keeping upstream usage negligible
        maxConnections = 250;
        maxConnectionsPerTorrent = 60;
        maxActiveDownloads = 5;
        maxActiveTorrents = 10;
        seedRatioLimit = 0.0; # Stop seeding immediately on download completion
      };

      vpn = {
        enable = true;
        portForwarding = {
          enable = true;
        };
      };

      prowlarr = {
        indexers = [
          # Anime
          {
            name = "Nyaa.si";
            priority = 10;
            "torrentBaseSettings.appMinimumSeeders" = 1;
          }
          {
            name = "Anime Tosho";
            priority = 10;
            "torrentBaseSettings.appMinimumSeeders" = 1;
          }
          {
            name = "SubsPlease";
            priority = 15;
            "torrentBaseSettings.appMinimumSeeders" = 1;
          }
          {
            name = "Tokyo Toshokan";
            priority = 15;
            "torrentBaseSettings.appMinimumSeeders" = 1;
          }
          {
            name = "Shana Project";
            priority = 15;
            "torrentBaseSettings.appMinimumSeeders" = 1;
          }

          # Movies & TV Shows
          {
            name = "Knaben";
            priority = 20;
            "torrentBaseSettings.appMinimumSeeders" = 1;
          }
          {
            name = "LimeTorrents";
            priority = 20;
            "torrentBaseSettings.appMinimumSeeders" = 1;
          }
          {
            name = "TorrentDownload";
            priority = 20;
            "torrentBaseSettings.appMinimumSeeders" = 1;
          }
          {
            name = "YTS";
            priority = 20;
            "torrentBaseSettings.appMinimumSeeders" = 1;
          }
          {
            name = "The Pirate Bay";
            priority = 25;
            "torrentBaseSettings.appMinimumSeeders" = 1;
          }
        ];
      };

      backup.enable = true;
    };
  };

  # Declarative share access on haven (direct local symlink ~/haven/data -> /data)
  networking.shares = {
    enable = true;
    entries.data = {
      host = "haven";
      localPath = "/data";
      isLocal = true;
      symlink = {
        enable = true;
        path = "/home/luka/haven/data";
      };
    };
  };

  # A new Samba password takes effect without a reboot
  sops.secrets.smb_data_password.restartUnits = ["samba-users.service"];
  sops.secrets.bark_device_keys.restartUnits = ["bark-bridge.service"];

  # Encrypted backups of haven server services into local repository (/var/backup/restic)
  # Disabled for now; the settings below are kept so it can be switched back on
  backup = {
    enable = false;
    client = {
      enable = true;
      repository = "/var/backup/restic";
      timerConfig = {
        OnCalendar = "*-*-01/2 04:00:00"; # Every 2 days at 04:00
        Persistent = true;
        RandomizedDelaySec = "15m";
      };
      # Runs are ~48h apart (plus the random delay), so one missed run alerts at 60h
      maxAgeHours = 60;
      # Retention: the module default for local repositories (7 daily, 4 weekly,
      # 12 monthly, 1 yearly), so a file deleted or damaged by mistake can still be
      # restored weeks later
      # Service state (Immich, Paperless, Vaultwarden, AdGuard, ntfy, Beszel, Uptime Kuma,
      # Arr backups and the PostgreSQL dump) is registered by the server modules
      # themselves via server.backup; only host-specific data is listed here.
      paths = [
        "/data" # Shared data & paperless inbox
      ];
      exclude = [
        # Already a backup copy (old photos, lantern backup); re-backing it up into
        # the local repository on the same disk only doubles it and fills the disk
        "/data/backups"
        "**/db.sqlite3-wal"
        "**/db.sqlite3-shm"
      ];
    };
  };

  # System-wide WireGuard VPN tunnel
  networking.systemVPN = {
    enable = true;
    physicalInterface = "eno1";
    wgConfFile = config.sops.secrets.system_wireguard_conf.path;
    extraTunnelInterfaces = [
      "wg-br"
      "veth-+"
      "wg0"
    ];
    trustedInterfaces = [
      "docker0"
      "podman0"
      "br-+"
    ];
    # Tailscale (100.64.0.0/10) is reached through tailscale0, never the LAN interface
    lanSubnets = ["192.168.0.0/24"];
    bypass = {
      users = ["luka"];
      services = [
        # Upstream push for iOS must get out even while the tunnel is down,
        # otherwise "VPN down" alerts never arrive (only a topic hash leaves)
        "ntfy-sh"
        # Auto-deploy must be able to fetch a fix for a broken tunnel
        "nixos-upgrade"
      ];
    };
    # haven resolves through its own AdGuard (networking.nameservers = 127.0.0.1),
    # whose upstream queries still go through the tunnel
    splitDns.useTunnelResolver = false;
  };
}
