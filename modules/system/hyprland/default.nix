{
  pkgs,
  lib,
  ...
}: let
  inherit (lib) mkOption types;

  monitorSubmodule = types.submodule {
    options = {
      output = mkOption {
        type = types.str;
        default = "";
        description = "Hyprland monitor output name or desc:<EDID description> (empty string matches any unconfigured monitor).";
      };

      mode = mkOption {
        type = types.str;
        default = "preferred";
        description = "Resolution and refresh rate (e.g. '2560x1440@165' or 'preferred').";
      };

      position = mkOption {
        type = types.str;
        default = "auto";
        description = "Display coordinates (e.g. '1920x0' or 'auto').";
      };

      scale = mkOption {
        type = types.either types.number types.str;
        default = 1;
        description = "Display scaling factor (number or 'auto').";
      };
    };
  };

  workspaceSubmodule = types.submodule {
    options = {
      workspace = mkOption {
        type = types.str;
        description = "Workspace identifier or name (e.g. '1').";
      };

      monitor = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Target monitor output/desc binding for this workspace.";
      };

      default = mkOption {
        type = types.bool;
        default = false;
        description = "Mark this workspace as the default workspace on its assigned monitor.";
      };
    };
  };
in {
  options.displays = {
    monitors = mkOption {
      type = types.listOf monitorSubmodule;
      default = [{}];
      description = "Declarative Hyprland monitor definitions for this host.";
    };

    workspaces = mkOption {
      type = types.listOf workspaceSubmodule;
      default = [];
      description = "Declarative Hyprland workspace-to-monitor bindings for this host.";
    };

    drmDevices = mkOption {
      type = types.listOf types.str;
      default = [];
      description = "Ordered DRM device paths passed via AQ_DRM_DEVICES (empty leaves automatic detection).";
    };
  };

  config = {
    programs.hyprland = {
      enable = true;
      xwayland.enable = true;
    };

    xdg.portal = {
      enable = true;
      config = {
        common.default = "*";
        hyprland = {
          default = ["hyprland" "gtk"];
          "org.freedesktop.impl.portal.FileChooser" = "termfilechooser";
        };
      };
      extraPortals = with pkgs; [
        xdg-desktop-portal-gtk
        xdg-desktop-portal-termfilechooser
      ];
    };

    fonts.packages = with pkgs; [
      nerd-fonts.jetbrains-mono
      font-awesome
      noto-fonts
      noto-fonts-color-emoji
    ];

    security.polkit.enable = true;
    services.gnome.gnome-keyring.enable = true;
    services.upower.enable = true;
  };
}
