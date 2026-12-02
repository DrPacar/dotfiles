{osConfig, ...}: let
  hasBattery = osConfig.device.hasBattery or false;
in {
  programs.noctalia = {
    enable = true;

    settings = {
      shell = {
        font_family = "JetBrainsMono Nerd Font";
        screenshot = {
          directory = "~/Pictures/Screenshots";
          copy_to_clipboard = true;
          save_to_file = true;
          freeze_screen = true;
          close_on_copy = true;
        };
      };

      theme = {
        mode = "dark";
        source = "builtin";
        builtin = "Tokyo-Night";
      };

      wallpaper = {
        enabled = true;
        fill_mode = "crop";
        default = {
          path = "${../../../../wallpapers/rest.png}";
        };
        directory = "${../../../../wallpapers}";
        automation = {
          enabled = true;
          interval_seconds = 300;
          order = "random";
        };
        transition = ["fade"];
        transition_duration = 1500.0;
      };

      idle = {
        pre_action_fade_seconds = 5.0;
        behavior =
          if hasBattery
          then {
            lock = {
              timeout = 600;
              action = "lock";
              enabled = true;
            };
            screen-off = {
              timeout = 660;
              action = "screen_off";
              enabled = true;
            };
            suspend = {
              timeout = 1800;
              action = "suspend";
              enabled = true;
            };
          }
          else {
            screen-off = {
              timeout = 300;
              action = "screen_off";
              enabled = true;
            };
            lock = {
              timeout = 1800;
              action = "lock";
              enabled = true;
            };
            suspend = {
              timeout = 3600;
              action = "suspend";
              enabled = true;
            };
          };
      };

      location = {
        auto_locate = true;
      };

      weather = {
        enabled = true;
        unit = "metric";
      };
    };
  };
}
