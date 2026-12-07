{
  lib,
  mod,
  ...
}: {
  imports =
    lib.concatMap mod [
      # gui
      "gnome"
    ]
    ++ [
      ../base-packages.nix
    ];

  # Declarative CIFS automount of /data from haven (Tailscale IP works both remotely and locally)
  networking.shares = {
    enable = true;
    entries.data = {
      host = "100.64.0.1";
      # Login from sops; the credentials file is root-only, the transport encrypted
      username = "luka";
      passwordSecret = "smb_data_password";
      symlink = {
        enable = true;
        path = "/home/luka/haven/data";
      };
    };
  };

  # Do not use haven / Tailnet DNS on this mobile client
  client.tailscale.acceptDns = false;
}
