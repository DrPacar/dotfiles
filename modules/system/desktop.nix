# Desktop profile shared by lighthouse and raindrop: audio, printing, graphics
# and the plumbing GUI apps expect. Imported via configurations/hosts/base-packages.nix.
{pkgs, ...}: {
  hardware.graphics.enable = true;

  # Audio
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    pulse.enable = true;
  };

  services.printing = {
    enable = true;
    drivers = with pkgs; [
      brlaser
      gutenprint
    ];
  };

  services.flatpak.enable = true;

  # Removable drives and phones in file managers
  services.udisks2.enable = true;

  # Dynamic linker for prebuilt binaries (JetBrains IDEs)
  programs.nix-ld.enable = true;
}
