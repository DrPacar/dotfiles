{pkgs, ...}: let
  zenSync = pkgs.writeShellApplication {
    name = "zen-sync";
    # nh, sudo, systemctl and zen-beta come from the system profile.
    runtimeInputs = with pkgs; [coreutils findutils gnused];
    text = builtins.readFile ./zen_sync.sh;
  };
in {
  home.packages = [zenSync];
}
