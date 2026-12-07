# Front end for tu-vpn.service from modules/system/openconnect.nix
{pkgs, ...}: let
  tuVpn = pkgs.writeShellApplication {
    name = "tu-vpn";
    # systemctl and journalctl come from the host, matching its systemd
    runtimeInputs = with pkgs; [coreutils iproute2 libnotify];
    text = builtins.readFile ./tu_vpn.sh;
  };
in {
  home.packages = [tuVpn];
}
