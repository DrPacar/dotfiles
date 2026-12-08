{pkgs, ...}: let
  # Discord 1.0.171 dropped the legacy module updater, so the nixpkgs build
  # dies with "Cannot find module 'discord_desktop_core'". Without an active
  # updater the bootstrap only looks for modules under build_info.json's
  # localModulesRoot, so point it at the modules nixpkgs already ships.
  # Drop this once nixpkgs sets it itself.
  unwrapped = pkgs.discord.unwrappedDiscord.overrideAttrs (old: {
    postInstall =
      (old.postInstall or "")
      + ''
        bi=$out/opt/Discord/resources/build_info.json
        ${pkgs.jq}/bin/jq --arg root "$out/opt/Discord/modules" \
          '. + {localModulesRoot: $root}' "$bi" > "$bi.new"
        mv "$bi.new" "$bi"
      '';
  });
in {
  home.packages = [
    (pkgs.discord.override {unwrappedDiscord = unwrapped;})
  ];
}
