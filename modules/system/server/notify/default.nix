{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf mkMerge optionalAttrs;
  cfg = config.server;
  notifyCfg = cfg.notify;
  authCfg = notifyCfg.auth;
  ntfy = import ./_lib.nix {inherit config lib pkgs;};
  ntfyPkg = config.services.ntfy-sh.package or pkgs.ntfy-sh;

  ntfyServeAuthWrapper = pkgs.writeShellApplication {
    name = "ntfy-serve-with-auth";
    runtimeInputs = [
      ntfyPkg
      pkgs.coreutils
      pkgs.gnugrep
    ];
    text = ''
      ADMIN_PASS="$(tr -d '\r\n' < "$CREDENTIALS_DIRECTORY/ntfy-admin-pass")"
      PUB_TOKEN="$(tr -d '\r\n' < "$CREDENTIALS_DIRECTORY/ntfy-publish-token")"
      RAND_PASS="$(dd if=/dev/urandom bs=32 count=1 2>/dev/null | od -An -tx1 | tr -d ' \n')"

      extract_hash() {
        printf '%s\n%s\n' "$1" "$1" \
          | ntfy user hash 2>/dev/null \
          | grep -oE '[$]2[aby][$][0-9]+[$][./A-Za-z0-9]+' \
          | tail -n1
      }

      ADMIN_HASH="$(extract_hash "$ADMIN_PASS")"
      PUB_HASH="$(extract_hash "$RAND_PASS")"

      if [ -z "$ADMIN_HASH" ] || [ -z "$PUB_HASH" ]; then
        echo "ERROR: Failed to generate bcrypt hash for declarative ntfy auth." >&2
        exit 1
      fi

      export NTFY_AUTH_USERS="${authCfg.adminUser}:''${ADMIN_HASH}:admin,publisher:''${PUB_HASH}:user"
      export NTFY_AUTH_ACCESS="publisher:*:wo"
      export NTFY_AUTH_TOKENS="publisher:''${PUB_TOKEN}:internal-services"

      exec ntfy serve -c /etc/ntfy/server.yml
    '';
  };
in {
  config = mkIf (cfg.enable && notifyCfg.enable) {
    assertions = [
      {
        assertion = notifyCfg.topic != "";
        message = "server.notify: 'topic' cannot be empty.";
      }
      {
        assertion = notifyCfg.alertTopic != "";
        message = "server.notify: 'alertTopic' cannot be empty.";
      }
      {
        assertion = !authCfg.enable || authCfg.passwordFile != null;
        message = "server.notify.auth: 'passwordFile' must be set when auth.enable = true.";
      }
      {
        assertion = !authCfg.enable || authCfg.publishTokenFile != null;
        message = "server.notify.auth: 'publishTokenFile' must be set when auth.enable = true.";
      }
    ];

    # Share write-only publish token with media-stack writers (sonarr, radarr, qbittorrent) & root
    sops.secrets.ntfy_publish_token = mkIf authCfg.enable {
      group = "media";
      mode = "0440";
      restartUnits = ["ntfy-sh.service"];
    };

    services.ntfy-sh = {
      enable = true;
      settings =
        {
          base-url = ntfy.baseUrl;
          listen-http = "127.0.0.1:${toString notifyCfg.port}";
          behind-proxy = true;
          web-root = "app";
          cache-duration = notifyCfg.cacheDuration;
          cache-startup-queries = "pragma journal_mode = WAL;";
          keepalive-interval = notifyCfg.keepaliveInterval;
        }
        // optionalAttrs authCfg.enable {
          auth-default-access = "deny-all";
        }
        // optionalAttrs (notifyCfg.upstreamBaseUrl != null) {
          upstream-base-url = notifyCfg.upstreamBaseUrl;
        }
        // optionalAttrs (notifyCfg.exemptHosts != []) {
          visitor-request-limit-exempt-hosts = lib.concatStringsSep "," notifyCfg.exemptHosts;
        };
    };

    systemd.services.ntfy-sh = {
      # Ensure settings changes trigger a restart even when ExecStart uses /etc/ntfy/server.yml
      restartTriggers = lib.optional authCfg.enable config.environment.etc."ntfy/server.yml".source;

      serviceConfig = mkMerge [
        {
          Restart = "on-failure";
          RestartSec = "5s";
        }
        (mkIf notifyCfg.resources.enable {
          CPUWeight = notifyCfg.resources.cpuWeight;
          IOWeight = notifyCfg.resources.ioWeight;
          MemoryHigh = notifyCfg.resources.memoryHigh;
          MemoryMax = notifyCfg.resources.memoryMax;
        })
        (mkIf authCfg.enable {
          LoadCredential = [
            "ntfy-admin-pass:${authCfg.passwordFile}"
            "ntfy-publish-token:${authCfg.publishTokenFile}"
          ];
          ExecStart = lib.mkForce (lib.getExe ntfyServeAuthWrapper);
        })
      ];
    };
  };
}
