# Shared helper functions across server modules (notification dispatch wrapper).
# Prefixed with '_' so lib/mod.nix does not auto-import this helper directly as a NixOS module.
{
  mkNotifyBin = {
    pkgs,
    lib,
    config,
    enable,
    handler,
    name,
    title,
    topic ? null,
  }: let
    notifyCfg = config.server.notify or {};
    targetTopic =
      if topic != null
      then topic
      else (notifyCfg.alertTopic or "alerts");
    tokenFile =
      if (notifyCfg.auth.enable or false)
      then (notifyCfg.auth.publishTokenFile or null)
      else null;
  in
    if !enable
    then ""
    else if handler != null
    then
      if builtins.isString handler
      then let
        customHandler = pkgs.writeShellApplication {
          inherit name;
          text = ''
            export PATH="''${PATH:+$PATH:}/run/current-system/sw/bin"
            ${handler}
          '';
        };
      in "${customHandler}/bin/${name}"
      else lib.getExe handler
    else if (notifyCfg.enable or false)
    then let
      defaultHandler = pkgs.writeShellApplication {
        inherit name;
        runtimeInputs = [
          pkgs.curl
          pkgs.coreutils
        ];
        text = ''
          MSG="''${1:-${title} notification}"
          TAG="''${2:-warning}"
          PRIORITY="default"
          case "$TAG" in
            *rotating_light* | *warning* | *fire* | *skull* | *sos* | *exclamation* | *red_circle* | *no_entry* | *alert* | *bangbang* | *boom* | x)
              PRIORITY="high"
              ;;
          esac
          AUTH_ARGS=()
          ${lib.optionalString (tokenFile != null) ''
            if [ -r "${toString tokenFile}" ]; then
              TOKEN="$(tr -d '\r\n' < "${toString tokenFile}")"
              if [ -n "$TOKEN" ]; then
                AUTH_ARGS=(-H "Authorization: Bearer $TOKEN")
              fi
            fi
          ''}
          curl -fsS -m 5 \
            "''${AUTH_ARGS[@]}" \
            -H "Title: ${title}" \
            -H "Tags: $TAG" \
            -H "Priority: $PRIORITY" \
            -d "$MSG" \
            "http://127.0.0.1:${toString (notifyCfg.port or 2586)}/${targetTopic}" >/dev/null
        '';
      };
    in "${defaultHandler}/bin/${name}"
    else "";
}
