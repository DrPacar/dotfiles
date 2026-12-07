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

  # Keeps Samba's account database in line with server.samba.users
  usersSyncScript = pkgs.writeShellApplication {
    name = "samba-users-sync";
    runtimeInputs = [config.services.samba.package pkgs.coreutils pkgs.gawk];
    text = ''
      declare -A wanted=(${lib.concatStringsSep " " (lib.mapAttrsToList (n: u: "[${lib.escapeShellArg n}]=${lib.escapeShellArg u.passwordFile}") sCfg.users)})

      existing=$(pdbedit -L 2>/dev/null | awk -F: '{print $1}')

      for user in "''${!wanted[@]}"; do
        file="''${wanted[$user]}"
        if [ ! -r "$file" ]; then
          echo "ERROR: [samba-users] password file for '$user' is not readable: $file" >&2
          exit 1
        fi
        password=$(head -n1 "$file" | tr -d '\r\n')
        if [ -z "$password" ]; then
          echo "ERROR: [samba-users] password file for '$user' is empty" >&2
          exit 1
        fi
        if grep -qxF "$user" <<<"$existing"; then
          printf '%s\n%s\n' "$password" "$password" | smbpasswd -s "$user" >/dev/null
          echo "Updated Samba password for $user"
        else
          printf '%s\n%s\n' "$password" "$password" | smbpasswd -s -a "$user" >/dev/null
          echo "Added Samba user $user"
        fi
      done

      # Accounts no longer configured lose access
      while read -r user; do
        [ -n "$user" ] || continue
        if [ -z "''${wanted[$user]+set}" ]; then
          pdbedit -x -u "$user" >/dev/null
          echo "Removed Samba user $user"
        fi
      done <<<"$existing"
    '';
  };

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

        # Transport protection: encryption, and signing wherever no guest needs to get in
        "server smb encrypt" = sCfg.encryption;
        "server signing" =
          if sCfg.guestAccess
          then "auto"
          else "mandatory";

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
      {
        assertion = !(sCfg.guestAccess && sCfg.encryption == "required");
        message = "server.samba: guest sessions cannot encrypt; 'encryption = \"required\"' needs 'guestAccess = false'.";
      }
      {
        assertion = lib.all (u: config.users.users ? ${u}) (lib.attrNames sCfg.users);
        message = "server.samba.users: every Samba user must be an existing Unix user.";
      }
      {
        assertion = lib.all (u: !(lib.hasPrefix builtins.storeDir u.passwordFile)) (lib.attrValues sCfg.users);
        message = "server.samba.users: 'passwordFile' must not point into the Nix store.";
      }
      {
        # Without guests, a share nobody can log in to is a misconfiguration
        assertion = sCfg.guestAccess || sCfg.shares == {} || sCfg.users != {};
        message = "server.samba: shares without guest access need at least one entry in 'server.samba.users'.";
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
      openFirewall = false;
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
      openFirewall = false;
      workgroup = "WORKGROUP";
      hostname = config.networking.hostName;
      interface = sCfg.wsddInterface;
    };

    # Firewall: SMB (+ NetBIOS when enabled) on the configured interfaces, WS-Discovery
    # only where wsdd announces; interface/source scoping via server.firewall.
    server.firewall.rules = mkIf sCfg.openFirewall {
      samba = {
        tcp = [445] ++ optionals (!sCfg.disableNetbios) [139];
        udp = optionals (!sCfg.disableNetbios) [137 138];
        # Fall back to server.firewall.interfaces when Samba is not interface-bound
        interfaces = mkIf (sb.externalInterfaces != []) sb.externalInterfaces;
      };
      samba-wsdd = mkIf sCfg.wsdd {
        tcp = [5357];
        udp = [3702];
        interfaces =
          if sCfg.wsddInterface != null
          then [sCfg.wsddInterface]
          else mkIf (sb.externalInterfaces != []) sb.externalInterfaces;
      };
    };

    systemd.slices.system-samba = mkIf sCfg.resources.enable {
      sliceConfig = {
        CPUWeight = sCfg.resources.cpuWeight;
        IOWeight = sCfg.resources.ioWeight;
        MemoryHigh = sCfg.resources.memoryHigh;
        MemoryMax = sCfg.resources.memoryMax;
      };
    };

    systemd.services = lib.mkMerge [
      # Samba accounts are created and updated before smbd accepts connections
      (mkIf (sCfg.users != {}) {
        samba-users = {
          description = "Sync Samba accounts with server.samba.users";
          wantedBy = ["samba-smbd.service"];
          before = ["samba-smbd.service"];
          after = ["systemd-tmpfiles-setup.service"];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = lib.getExe usersSyncScript;
          };
        };
      })
      (mkIf (sCfg.resources.enable && sCfg.wsdd) {
        samba-wsdd.serviceConfig = {
          Slice = "system-samba.slice";
        };
      })
    ];

    server.infraChecks = [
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
      health = {
        units = lib.optionals sCfg.watchdog.enable (
          ["samba-smbd.service"]
          ++ optionals (!sCfg.disableNetbios) ["samba-nmbd.service"]
          ++ optionals sCfg.enableWinbindd ["samba-winbindd.service"]
          ++ optionals sCfg.wsdd ["samba-wsdd.service"]
        );
        inherit (sCfg.watchdog) failureThreshold startGraceSec;
        inherit (sb) notifyBin;
        probes = [
          {
            name = "SMB listener";
            type = "tcp";
            port = 445;
            unit = "samba-smbd.service";
          }
        ];
      };
    };
  };
}
