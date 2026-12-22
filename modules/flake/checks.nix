{inputs, ...}: {
  imports = [inputs.git-hooks-nix.flakeModule];

  perSystem = _: {
    # End-to-end VM test of the server modules (supervision, hardening, firewall)
    checks.server-vm = import ../system/server/_tests/vm.nix {flake = inputs.self;};
    # VM test of the Bark push server and the ntfy -> Bark bridge
    checks.bark-vm = import ../system/server/bark/_tests/vm.nix {flake = inputs.self;};
    # End-to-end VM test of the system VPN (killswitch, bypass, DNS, watchdog)
    checks.system-vpn-vm = import ../system/network/system_vpn/_tests/vm.nix {flake = inputs.self;};

    pre-commit.settings = {
      src = ../..;
      hooks = {
        treefmt.enable = true;

        # nix
        nil.enable = true;
        statix.enable = true; # reads statix.toml
        deadnix = {
          enable = true;
          excludes = ["hardware-configuration\\.nix$"];
        };

        # shell
        shellcheck.enable = true;

        # GitHub Actions
        actionlint.enable = true;

        # markdown
        markdownlint = {
          enable = true;
          settings.configuration = {
            MD013 = false;
            no-inline-html = false;
          };
        };
      };
    };
  };
}
