{inputs, ...}: let
  zenSettings = import ./_settings.nix;
  extensions = import ../_extensions.nix {
    exclude = ["{3c078156-979c-498b-8990-85f7987dd929}"]; # Excludes Sidebery
  };
  searchSettings = import ../_searches.nix;
  bookmarkSettings = import ../_bookmarks.nix;
in {
  imports = [inputs.zen-browser.homeModules.beta];

  programs.zen-browser = {
    enable = true;
    policies = extensions;

    profiles.default = {
      id = 0;
      name = "default";
      path = "default";
      isDefault = true;

      settings = zenSettings;
      search = searchSettings;
      bookmarks = bookmarkSettings;
      userChrome = builtins.readFile ./userChrome.css;
      userContent = builtins.readFile ./userContent.css;

      mods = [
        "253a3a74-0cc4-47b7-8b82-996a64f030d5" # Floating History
        "906c6915-5677-48ff-9bfc-096a02a72379" # Floating Status Bar
        "a6335949-4465-4b71-926c-4a52d34bc9c0" # Better Find Bar
        "e122b5d9-d385-4bf8-9971-e137809097d0" # No Top Sites
        "f7c71d9a-bce2-420f-ae44-a64bd92975ab" # Better Unloaded Tabs
        "fd24f832-a2e6-4ce9-8b19-7aa888eb7f8e" # Quietify
        "d8b79d4a-6cba-4495-9ff6-d6d30b0e94fe" # Better Active Tab
        "58649066-2b6f-4a5b-af6d-c3d21d16fc00" # Private Mode Highlighting
      ];

      # --- Multi-Account Containers ---
      containersForce = true;
      containers = {
        "Private" = {
          color = "pink";
          icon = "fingerprint";
          id = 1;
        };
        "Education" = {
          color = "purple";
          icon = "circle";
          id = 2;
        };
        "Work" = {
          color = "turquoise";
          icon = "briefcase";
          id = 3;
        };
        "Chess" = {
          color = "green";
          icon = "circle";
          id = 4;
        };
      };

      # --- Workspaces / Spaces ---
      spacesForce = true;
      spaces = {
        "Private" = {
          id = "d4e5f6a1-8901-23ab-cdef-4567890123ab";
          position = 100;
          icon = "🏠";
          container = 1;
        };
        "Education" = {
          id = "f6a1b2c3-0123-45ab-cdef-6789012345ab";
          position = 200;
          icon = "🎓";
          container = 2;
          routes = {
            tuwien = {
              reference = "tuwien.ac.at";
              matchType = "contains";
            };
          };
        };
        "Work" = {
          id = "e5f6a1b2-9012-34ab-cdef-5678901234ab";
          position = 300;
          icon = "💻";
          container = 3;
        };
        "Chess" = {
          id = "a1b2c3d4-1234-56ab-cdef-7890123456ab";
          position = 400;
          icon = "♟️";
          container = 4;
          routes = {
            chess-com = {
              reference = "chess.com";
              matchType = "contains";
            };
            lichess = {
              reference = "lichess.org";
              matchType = "contains";
            };
          };
        };
      };

      # --- Space Routing ---
      spaceRouting = {
        force = true;
        defaultExternalRoute = "most-recent-space";
      };

      # --- Pinned Tabs ---
      pinsForce = true;
      pinsForceAction = "remove";
      pins = {
        # --- Global Pins (Essentials) ---
        "WhatsApp" = {
          id = "4fb8d8ca-6a44-495d-a649-d7ba143087d4";
          url = "https://web.whatsapp.com";
          isEssential = true;
          position = 10;
        };
        "Gmail" = {
          id = "7b057cb0-2bc7-4549-8063-47e997f07810";
          url = "https://mail.google.com";
          isEssential = true;
          position = 20;
        };
        "Notion" = {
          id = "7f58b465-f3dc-4527-95fa-ad8d5ce3704a";
          url = "https://www.notion.so";
          isEssential = true;
          position = 30;
        };
        "Notion Calendar" = {
          id = "9e42b642-0783-4b98-ba53-eb9973a072ca";
          url = "https://calendar.notion.so";
          isEssential = true;
          position = 40;
        };
        "Dashboard" = {
          id = "9f5246cb-25d3-4b9d-b7ce-5097027f5099";
          url = "https://lukpac.dev";
          isEssential = true;
          position = 50;
        };

        # --- Private Pinned Tabs ---
        "Claude (Private)" = {
          id = "a7208a35-8444-4aca-8cba-c5c5069091b9";
          url = "https://claude.ai";
          container = 1;
          workspace = "d4e5f6a1-8901-23ab-cdef-4567890123ab";
          position = 101;
        };
        "Gemini (Private)" = {
          id = "f94f025e-c533-4c8e-80f8-f3761fea7c30";
          url = "https://gemini.google.com";
          container = 1;
          workspace = "d4e5f6a1-8901-23ab-cdef-4567890123ab";
          position = 102;
        };
        "Seerr" = {
          id = "db4f4d7f-1001-4d92-8685-fc7217a66783";
          url = "https://seerr.media.lukpac.dev";
          container = 1;
          workspace = "d4e5f6a1-8901-23ab-cdef-4567890123ab";
          position = 103;
        };
        "Jellyfin" = {
          id = "bb3f3165-edf7-44ff-898b-c42f42331fbf";
          url = "https://jellyfin.media.lukpac.dev";
          container = 1;
          workspace = "d4e5f6a1-8901-23ab-cdef-4567890123ab";
          position = 104;
        };

        # --- Education Pinned Tabs ---
        "Claude (Education)" = {
          id = "1f2b1553-4e09-494b-8c7a-d737f7139f8f";
          url = "https://claude.ai";
          container = 2;
          workspace = "f6a1b2c3-0123-45ab-cdef-6789012345ab";
          position = 201;
        };
        "Gemini (Education)" = {
          id = "16e4030b-0051-4ccf-b9a0-1229ec8892cf";
          url = "https://gemini.google.com";
          container = 2;
          workspace = "f6a1b2c3-0123-45ab-cdef-6789012345ab";
          position = 202;
        };
        "Tiss" = {
          id = "5de18174-4247-465d-bbb4-a99ad8f44adf";
          url = "https://tiss.tuwien.ac.at/";
          container = 2;
          workspace = "f6a1b2c3-0123-45ab-cdef-6789012345ab";
          position = 203;
        };
        "Tuwel" = {
          id = "f40fe568-5101-4c41-a47a-8515e095bdc8";
          url = "https://tuwel.tuwien.ac.at/my";
          container = 2;
          workspace = "f6a1b2c3-0123-45ab-cdef-6789012345ab";
          position = 204;
        };

        # --- Work Pinned Tabs ---
        "Claude (Work)" = {
          id = "74c7e342-d1bd-4d61-9dc6-1e70af8317dd";
          url = "https://claude.ai";
          container = 3;
          workspace = "e5f6a1b2-9012-34ab-cdef-5678901234ab";
          position = 301;
        };
        "Gemini (Work)" = {
          id = "abfd581b-b48c-4d7c-87b9-e79bf08f1ed7";
          url = "https://gemini.google.com";
          container = 3;
          workspace = "e5f6a1b2-9012-34ab-cdef-5678901234ab";
          position = 302;
        };
        "GitHub Repos" = {
          id = "d90283de-3950-4cc0-9f93-3bc027719518";
          url = "https://github.com/DrPacar?tab=repositories";
          container = 3;
          workspace = "e5f6a1b2-9012-34ab-cdef-5678901234ab";
          position = 303;
        };

        # --- Chess Pinned Tabs ---
        "Claude (Chess)" = {
          id = "3e8a6c6f-5db4-4355-9fb1-b3a9396750ed";
          url = "https://claude.ai";
          container = 4;
          workspace = "a1b2c3d4-1234-56ab-cdef-7890123456ab";
          position = 401;
        };
        "Gemini (Chess)" = {
          id = "c6f176c4-a342-42e6-af32-5b953081a910";
          url = "https://gemini.google.com";
          container = 4;
          workspace = "a1b2c3d4-1234-56ab-cdef-7890123456ab";
          position = 402;
        };
        "Chess.com Library" = {
          id = "4232d8fa-99f8-4d08-ba70-788550c044d7";
          url = "https://www.chess.com/library";
          container = 4;
          workspace = "a1b2c3d4-1234-56ab-cdef-7890123456ab";
          position = 403;
        };
        "Chess.com Events" = {
          id = "a1b48d30-cff2-48c8-b349-6904a60ca245";
          url = "https://www.chess.com/events";
          container = 4;
          workspace = "a1b2c3d4-1234-56ab-cdef-7890123456ab";
          position = 404;
        };
        "Lichess" = {
          id = "7f6a063d-1770-4ad1-b617-acbce6fe8395";
          url = "https://lichess.org";
          container = 4;
          workspace = "a1b2c3d4-1234-56ab-cdef-7890123456ab";
          position = 405;
        };
      };

      # --- Keyboard Shortcuts ---
      keyboardShortcuts = [
        {
          id = "key_selectTab1";
          disabled = true;
        }
        {
          id = "key_selectTab2";
          disabled = true;
        }
        {
          id = "key_selectTab3";
          disabled = true;
        }
        {
          id = "key_selectTab4";
          disabled = true;
        }

        {
          id = "zen-workspace-switch-1";
          key = "1";
          modifiers = {
            control = false;
            alt = true;
            shift = false;
            meta = false;
            accel = false;
          };
        }
        {
          id = "zen-workspace-switch-2";
          key = "2";
          modifiers = {
            control = false;
            alt = true;
            shift = false;
            meta = false;
            accel = false;
          };
        }
        {
          id = "zen-workspace-switch-3";
          key = "3";
          modifiers = {
            control = false;
            alt = true;
            shift = false;
            meta = false;
            accel = false;
          };
        }
        {
          id = "zen-workspace-switch-4";
          key = "4";
          modifiers = {
            control = false;
            alt = true;
            shift = false;
            meta = false;
            accel = false;
          };
        }
      ];

      # --- Extension Toolbar Placement ---
      extensionButtons = {
        "nav-bar" = [
          "{446900e4-71c2-419f-a6a7-df9c091e268b}" # Bitwarden
        ];
        "unified-extensions-area" = [
          "adguardadblocker@adguard.com"
          "sponsorBlocker@ajay.app"
          "{74145f27-f039-47ce-a470-a662b129930a}" # ClearURLs
          "{762f9885-5a13-4abd-9c77-433dcd38b8fd}" # Return YouTube Dislikes
          "{c2c003ee-bd69-42a2-b0e9-6f34222cb046}" # Auto Tab Discard
          "{b86e4813-687a-43e6-ab65-0bde4ab75758}" # LocalCDN
          "{531906d3-e22f-4a6c-a102-8057b88a1a63}" # SingleFile
          "{22b0eca1-8c02-4c0d-a5d7-6604ddd9836e}" # Nicothin Space
        ];
      };
    };
  };
}
