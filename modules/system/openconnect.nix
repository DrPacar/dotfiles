# TU Wien VPN as a fixed systemd service.
#
# openconnect runs as root with arguments set here, so nothing the user passes can
# reach it (openconnect's --script or --pid-file would otherwise act as root). The
# credentials stay root-only and reach the service through systemd credentials;
# the TOTP secret is handed over as a file, never on the command line.
# The primary user may start and stop exactly this unit without a password (polkit);
# `tu-vpn` from Home Manager wraps that.
{
  config,
  lib,
  pkgs,
  ...
}: let
  user = config.user.primary;
  interface = "tu-vpn";

  connect = pkgs.writeShellApplication {
    name = "tu-vpn-connect";
    runtimeInputs = [pkgs.coreutils pkgs.openconnect];
    text = ''
      umask 077
      creds="$CREDENTIALS_DIRECTORY"
      tu_user="$(tr -d '\r\n' <"$creds/user")"
      password="$(tr -d '\r\n' <"$creds/pass")"
      totp="$(tr -d '\r\n ' <"$creds/totp")"

      if [[ $tu_user != *@* ]]; then
        tu_user="$tu_user@student.tuwien.ac.at"
      fi

      # openconnect wants "base32:" plus a padded secret
      totp="''${totp#base32:}"
      while ((''${#totp} % 8)); do totp+="="; done
      token_file="$RUNTIME_DIRECTORY/totp"
      printf 'base32:%s' "$totp" >"$token_file"

      exec openconnect \
        --non-inter \
        --passwd-on-stdin \
        --no-external-auth \
        --useragent "AnyConnect OpenConnect" \
        --interface ${interface} \
        --authgroup 1_TU_getunnelt \
        --user "$tu_user" \
        --token-mode totp \
        --token-secret "@$token_file" \
        vpn.tuwien.ac.at <<<"$password"
    '';
  };

  secretNames = ["tu_vpn_user" "tu_vpn_pass" "tu_vpn_totp"];
in {
  # Interactive use for other VPNs; it needs sudo with a password like anything else
  environment.systemPackages = [pkgs.openconnect];

  # Only the service reads the credentials
  sops.secrets = lib.genAttrs secretNames (_: {
    owner = "root";
    group = "root";
    mode = "0400";
  });

  systemd.services.tu-vpn = {
    description = "TU Wien VPN (openconnect)";
    wants = ["network-online.target"];
    after = ["network-online.target"];
    # Started on demand through `tu-vpn up`, never at boot
    restartIfChanged = false;

    serviceConfig = {
      Type = "simple";
      ExecStart = lib.getExe connect;
      # openconnect reconnects on its own; failing again usually means bad credentials,
      # and retrying those could lock the account
      Restart = "no";
      KillSignal = "SIGINT"; # lets openconnect log off and run vpnc-script disconnect

      LoadCredential = [
        "user:${config.sops.secrets.tu_vpn_user.path}"
        "pass:${config.sops.secrets.tu_vpn_pass.path}"
        "totp:${config.sops.secrets.tu_vpn_totp.path}"
      ];
      RuntimeDirectory = "tu-vpn";
      RuntimeDirectoryMode = "0700";
      UMask = "0077";
      PrivateTmp = true;
      ProtectHome = true;
      NoNewPrivileges = true;
    };
  };

  # The primary user may start, stop and restart tu-vpn.service without a password
  security.polkit.extraConfig = ''
    polkit.addRule(function (action, subject) {
      if (action.id == "org.freedesktop.systemd1.manage-units" &&
          action.lookup("unit") == "tu-vpn.service" &&
          subject.user == "${user}") {
        var verb = action.lookup("verb");
        if (verb == "start" || verb == "stop" || verb == "restart") {
          return polkit.Result.YES;
        }
      }
    });
  '';
}
