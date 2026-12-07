{
  lib,
  mod,
  ...
}: {
  imports =
    lib.concatMap mod [
      # applications
      "gaming"
      "virtualization"
      "kdeconnect"

      # gui
      "gnome"
    ]
    ++ [
      ../base-packages.nix
    ];

  # Declarative CIFS automount of /data from haven (direct LAN IP works even when Tailscale is off)
  networking.shares = {
    enable = true;
    entries.data = {
      host = "192.168.0.2";
      # Login from sops; the credentials file is root-only, the transport encrypted
      username = "luka";
      passwordSecret = "smb_data_password";
      symlink = {
        enable = true;
        path = "/home/luka/haven/data";
      };
    };
  };

  # Use haven / Tailnet DNS on lighthouse
  client.tailscale.acceptDns = true;
}
