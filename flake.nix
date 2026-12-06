{
  description = "NixOS and Home Manager configuration for lighthouse, raindrop and haven";

  inputs = {
    nixpkgs.url = "https://channels.nixos.org/nixos-unstable/nixexprs.tar.xz";
    nixpkgs-stable.url = "https://channels.nixos.org/nixos-26.11/nixexprs.tar.xz";
    systems.url = "github:nix-systems/default-linux";

    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Release branch matching nixpkgs-stable, for hosts pinned to the stable channel
    home-manager-stable = {
      url = "github:nix-community/home-manager/release-26.11";
      inputs.nixpkgs.follows = "nixpkgs-stable";
    };

    spicetify-nix = {
      url = "github:Gerg-L/spicetify-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nix-flatpak.url = "github:gmodena/nix-flatpak";

    zen-browser = {
      url = "github:0xc000022070/zen-browser-flake";
      inputs = {
        home-manager.follows = "home-manager";
        nixpkgs.follows = "nixpkgs";
      };
    };

    treefmt-nix = {
      url = "github:numtide/treefmt-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    git-hooks-nix = {
      url = "github:cachix/git-hooks.nix";
      inputs = {
        flake-compat.follows = "";
        nixpkgs.follows = "nixpkgs";
      };
    };

    noctalia = {
      url = "github:noctalia-dev/noctalia/cachix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    noctalia-greeter = {
      url = "github:noctalia-dev/noctalia-greeter";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nixflix = {
      url = "github:kiriwalawren/nixflix";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.treefmt-nix.follows = "treefmt-nix";
    };

    compress-yazi = {
      url = "github:KKV9/compress.yazi";
      flake = false;
    };
  };

  outputs = inputs @ {
    nixpkgs,
    flake-parts,
    home-manager,
    ...
  }:
    flake-parts.lib.mkFlake {inherit inputs;} {
      systems = ["x86_64-linux"];

      imports = [
        ./modules/flake/treefmt.nix
        ./modules/flake/checks.nix
        ./modules/flake/shell.nix
      ];

      flake = {
        nixosConfigurations = let
          hostDir = ./configurations/hosts;
          hosts = builtins.attrNames (
            lib.filterAttrs
            (_name: type: type == "directory")
            (builtins.readDir hostDir)
          );
          inherit (nixpkgs) lib;

          # Servers track the stable release (fewer breaking changes for stateful
          # services such as PostgreSQL, Immich and Paperless); desktops track unstable.
          stableHosts = ["haven"];
          channelFor = host:
            if builtins.elem host stableHosts
            then {
              nixpkgs = inputs.nixpkgs-stable;
              home-manager = inputs.home-manager-stable;
            }
            else {inherit nixpkgs home-manager;};

          mkMod = import ./lib/mod.nix {inherit lib;} ./.;
          modSys = mkMod "modules/system";
          modHome = mkMod "modules/home";
        in
          nixpkgs.lib.genAttrs hosts (host: let
            channel = channelFor host;
          in
            channel.nixpkgs.lib.nixosSystem {
              system = "x86_64-linux";
              specialArgs = {
                inherit inputs;
                mod = modSys;
              };

              modules = [
                (hostDir + "/${host}/configuration.nix")

                channel.home-manager.nixosModules.home-manager
                {
                  home-manager.useGlobalPkgs = true;
                  home-manager.useUserPackages = true;
                  home-manager.backupFileExtension = "backup";
                  home-manager.sharedModules = [
                    inputs.nix-flatpak.homeManagerModules.nix-flatpak
                    inputs.noctalia.homeModules.default
                  ];

                  home-manager.extraSpecialArgs = {
                    inherit inputs;
                    mod = modHome;
                  };
                }
              ];
            });
      };
    };
}
