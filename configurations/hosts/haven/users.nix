{pkgs, ...}: {
  user.primary = "luka";

  users.users.luka = {
    isNormalUser = true;
    extraGroups = [
      "wheel"
      "networkmanager"
      "video"
      "render"
    ];
    shell = pkgs.fish;
    # SSH authorized keys are managed via server.openssh.authorizedKeys (packages.nix)
  };

  # Passwordless sudo for wheel ensures administrative access via SSH without initial interactive password prompt
  security.sudo.wheelNeedsPassword = false;

  home-manager.users.luka = import ../../home/luka-haven.nix;
}
