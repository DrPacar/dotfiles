{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf;
  cfg = config.server.arr;
  notifyCfg = config.server.notify;
  notifyTokenFile =
    if (notifyCfg.auth.enable or false)
    then (notifyCfg.auth.publishTokenFile or null)
    else null;
in {
  config = mkIf (cfg.enable && cfg.seerr.enable && (notifyCfg.enable or false)) {
    sops.secrets.ntfy_publish_token = mkIf (notifyCfg.auth.enable or false) {
      restartUnits = ["seerr-ntfy-webhook.service"];
    };

    systemd.services.seerr-ntfy-webhook = {
      description = "Configure Seerr ntfy webhook notifications";
      # Must run strictly AFTER nixflix's seerr-notifications.service, which
      # disables unmanaged Seerr webhooks on activation/restart.
      after = ["seerr-setup.service" "seerr-notifications.service" "seerr.service" "ntfy-sh.service"];
      requires = ["seerr-setup.service" "seerr.service"];
      wants = ["seerr-notifications.service" "ntfy-sh.service"];
      partOf = ["seerr.service" "seerr-notifications.service"];
      wantedBy = ["multi-user.target" "seerr-notifications.service"];

      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        Slice = "arr.slice";
      };

      script = let
        notifyPort = toString (notifyCfg.port or 2586);
        notifyTopic = notifyCfg.topic or "media";
        seerrDomain =
          if cfg.domain != null
          then "https://${cfg.seerr.subdomain}.${cfg.domain}"
          else "http://${config.networking.hostName}:${toString cfg.seerr.port}";
        apiKeyFile = config.sops.secrets.arr_seerr_api_key.path;
      in ''
        for i in $(seq 1 30); do
          if [ -f "${apiKeyFile}" ] && ${pkgs.curl}/bin/curl -sf "http://127.0.0.1:${toString cfg.seerr.port}/api/v1/status" >/dev/null 2>&1; then
            break
          fi
          sleep 1
        done

        if [ -f "${apiKeyFile}" ]; then
          API_KEY=$(tr -d '\r\n' < "${apiKeyFile}")
          AUTH_HEADER=""
          ${lib.optionalString (notifyTokenFile != null) ''
          if [ -f "${toString notifyTokenFile}" ]; then
            NTFY_TOKEN=$(tr -d '\r\n' < "${toString notifyTokenFile}")
            if [ -n "$NTFY_TOKEN" ]; then
              AUTH_HEADER="Bearer $NTFY_TOKEN"
            fi
          fi
        ''}
          INNER_PAYLOAD=$(${pkgs.jq}/bin/jq -nc \
            --arg topic "${notifyTopic}" \
            --arg click "${seerrDomain}/requests" \
            '{topic: $topic, title: "🍿 Jellyseerr: {{subject}}", message: "{{message}}", click: $click, actions: [{action: "view", label: "In Jellyseerr öffnen", url: $click}]}')
          WEBHOOK_BODY=$(${pkgs.jq}/bin/jq -nc \
            --arg webhookUrl "http://127.0.0.1:${notifyPort}" \
            --arg jsonPayload "$INNER_PAYLOAD" \
            --arg authHeader "$AUTH_HEADER" \
            '{enabled: true, types: 130, options: ({webhookUrl: $webhookUrl, jsonPayload: $jsonPayload} + (if $authHeader != "" then {authHeader: $authHeader} else {} end))}')
          ${pkgs.curl}/bin/curl -sf -X POST \
            -H "X-Api-Key: $API_KEY" \
            -H "Content-Type: application/json" \
            -d "$WEBHOOK_BODY" \
            "http://127.0.0.1:${toString cfg.seerr.port}/api/v1/settings/notifications/webhook" >/dev/null || true
        else
          echo "Warning: Seerr API key secret ${apiKeyFile} not found, skipping webhook setup" >&2
        fi
      '';
    };
  };
}
