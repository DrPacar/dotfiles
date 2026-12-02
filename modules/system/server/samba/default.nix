{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf optionals;
  cfg = config.server;
  sCfg = cfg.samba;
  sb = import ./_lib.nix {inherit config lib pkgs;};
  inherit (import ../_lib.nix) mkWatchdogUnit;

  shareToSamba = _name: shareCfg:
    {
      inherit (shareCfg) path comment;
      "read only" =
        if shareCfg.readOnly
        then "yes"
        else "no";
      browseable =
        if shareCfg.browseable
        then "yes"
        else "no";
      "guest ok" =
        if (sCfg.guestAccess && shareCfg.guestOk)
        then "yes"
        else "no";
      "create mask" = "0664";
      "directory mask" = "0775";
    }
    // lib.optionalAttrs (!(sCfg.guestAccess && shareCfg.guestOk) && shareCfg.validUsers != []) {
      "valid users" = lib.concatStringsSep " " shareCfg.validUsers;
    }
    // lib.optionalAttrs (shareCfg.forceUser != null) {
      "force user" = shareCfg.forceUser;
    }
    // lib.optionalAttrs (shareCfg.forceGroup != null) {
      "force group" = shareCfg.forceGroup;
    }
    // shareCfg.extraConfig;

  globalSettings = lib.mkMerge [
    ({
        workgroup = "WORKGROUP";
        "server string" = "${config.networking.hostName} Samba Server";
        "netbios name" = config.networking.hostName;
        security = "user";
        "server min protocol" = sCfg.minProtocol;
        "server max protocol" = sCfg.maxProtocol;
        "map to guest" =
          if sCfg.guestAccess
          then "bad user"
          else "never";
        "guest account" = "nobody";

        # macOS and modern client enhancements
        "ea support" = "yes";
        "vfs objects" = "acl_xattr catia fruit streams_xattr";
        "fruit:metadata" = "stream";
        "fruit:model" = "MacSamba";
        "fruit:posix_rename" = "yes";
        "fruit:veto_appledouble" = "no";
        "fruit:wipe_intentionally_left_blank_rfork" = "yes";
        "fruit:delete_empty_adfiles" = "yes";

        # Throughput and latency tuning
        "deadtime" = toString sCfg.performance.deadtime;
        "keepalive" = "60";
        "server multi channel support" =
          if sCfg.performance.multichannel
          then "yes"
          else "no";
      }
      // lib.optionalAttrs sCfg.disableNetbios {
        "disable netbios" = "yes";
        "smb ports" = "445";
      }
      // lib.optionalAttrs (sCfg.bindInterfacesOnly && sb.effectiveInterfaces != []) {
        interfaces = lib.concatStringsSep " " sb.effectiveInterfaces;
        "bind interfaces only" = "yes";
      }
      // lib.optionalAttrs (sCfg.hostsAllow != []) {
        "hosts allow" = lib.concatStringsSep " " sCfg.hostsAllow;
      }
      // lib.optionalAttrs sCfg.performance.aio {
        "aio read size" = "1";
        "aio write size" = "1";
      }
      // lib.optionalAttrs sCfg.performance.sendfile {
        "use sendfile" = "yes";
      }
      // lib.optionalAttrs (sCfg.performance.minReceivefileSize > 0) {
        "min receivefile size" = toString sCfg.performance.minReceivefileSize;
      }
      // lib.optionalAttrs sCfg.performance.tcpNoDelay {
        "socket options" = "TCP_NODELAY IPTOS_LOWDELAY";
      }
      // lib.optionalAttrs sCfg.performance.disablePrinting {
        "load printers" = "no";
        printing = "bsd";
        "printcap name" = "/dev/null";
        "disable spoolss" = "yes";
      })
    sCfg.extraGlobalConfig
  ];

  watchdogScript = pkgs.writeShellApplication {
    name = "samba-watchdog";
    runtimeInputs = with pkgs; [
      systemd
      samba
      iproute2
      coreutils
    ];
    runtimeEnv =
      sb.commonEnv
      // {
        FAILURE_THRESHOLD = toString sCfg.watchdog.failureThreshold;
        NOTIFY_BIN = sb.notifyBin;
      };
    text = builtins.readFile ./scripts/watchdog.sh;
  };

  watchdogUnit = mkWatchdogUnit {
    inherit lib;
    name = "samba-watchdog";
    description = "Health check and auto-recovery for Samba";
    timerDescription = "Timer for Samba health check";
    script = watchdogScript;
    interval = sCfg.watchdog.interval;
  };
in {
  config = mkIf (cfg.enable && sCfg.enable) {
    assertions = [
      {
        assertion = lib.all (share: !(lib.hasPrefix builtins.storeDir (toString share.path))) (lib.attrValues sCfg.shares);
        message = "server.samba.shares: share 'path' must not point inside the Nix store.";
      }
      {
        assertion = sCfg.wsddInterface == null || sb.externalInterfaces == [] || builtins.elem sCfg.wsddInterface sb.externalInterfaces;
        message = "server.samba: 'wsddInterface' must be included in 'interfaces' when 'interfaces' is non-empty.";
      }
    ];

    # Ensure shared directories exist with proper ownership and permissions
    systemd.tmpfiles.rules =
      lib.mapAttrsToList (
        _name: share: "d ${share.path} 0775 ${
          if share.forceUser != null
          then share.forceUser
          else "root"
        } ${
          if share.forceGroup != null
          then share.forceGroup
          else "users"
        } -"
      )
      sCfg.shares;

    # Install cifs-utils for mounting and troubleshooting
    environment.systemPackages = [pkgs.cifs-utils];

    services.samba = {
      enable = true;
      openFirewall = sCfg.openFirewall && (sb.externalInterfaces == []) && (!sCfg.disableNetbios);
      nmbd.enable = !sCfg.disableNetbios;
      winbindd.enable = sCfg.enableWinbindd;

      settings =
        {
          global = globalSettings;
        }
        // (lib.mapAttrs shareToSamba sCfg.shares);
    };

    services.samba-wsdd = mkIf sCfg.wsdd {
      enable = true;
      openFirewall = sCfg.openFirewall && (sb.externalInterfaces == []);
      workgroup = "WORKGROUP";
      hostname = config.networking.hostName;
      interface = sCfg.wsddInterface;
    };

    # Firewall: scope strictly to non-loopback interfaces when configured, and avoid NetBIOS ports when disabled
    networking.firewall = lib.mkMerge [
      (mkIf (sCfg.openFirewall && sb.externalInterfaces != []) {
        interfaces = lib.genAttrs sb.externalInterfaces (iface: let
          wsddHere = sCfg.wsdd && (sCfg.wsddInterface == null || sCfg.wsddInterface == iface);
        in {
          allowedTCPPorts =
            [445]
            ++ optionals (!sCfg.disableNetbios) [139]
            ++ optionals wsddHere [5357];
          allowedUDPPorts =
            optionals (!sCfg.disableNetbios) [137 138]
            ++ optionals wsddHere [3702];
        });
      })
      (mkIf (sCfg.openFirewall && sb.externalInterfaces == [] && sCfg.disableNetbios) {
        allowedTCPPorts = [445];
      })
    ];

    systemd.slices.system-samba = mkIf sCfg.resources.enable {
      sliceConfig = {
        CPUWeight = sCfg.resources.cpuWeight;
        IOWeight = sCfg.resources.ioWeight;
        MemoryHigh = sCfg.resources.memoryHigh;
        MemoryMax = sCfg.resources.memoryMax;
      };
    };

    systemd.services = lib.mkMerge [
      (mkIf (sCfg.resources.enable && sCfg.wsdd) {
        samba-wsdd.serviceConfig = {
          Slice = "system-samba.slice";
        };
      })
      (mkIf sCfg.watchdog.enable {
        samba-watchdog = watchdogUnit.service;
      })
    ];

    systemd.timers.samba-watchdog = mkIf sCfg.watchdog.enable watchdogUnit.timer;

    server.dashboard.infraChecks = [
      {
        key = "samba";
        label = "Samba SMB";
        type = "tcp";
        port = 445;
        order = 20;
      }
    ];

    server.services.samba = {
      name = "Samba SMB";
      port = 445;
      monitors = [
        {
          name = "Samba SMB";
          type = "port";
          hostname = "127.0.0.1";
          port = 445;
          retryInterval = 30;
          group = "Netzwerk & Infrastruktur";
          order = 150;
        }
      ];
      check = {
        enable = sCfg.cli.enable;
        order = 120;
        label = "samba check";
        command = ["samba-ctl" "check"];
      };
    };
  };
}
