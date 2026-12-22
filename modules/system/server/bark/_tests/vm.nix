# NixOS VM test for server.bark: bark-server itself and the ntfy -> Bark bridge.
#
# APNs is unreachable from the VM, so the bridge is pointed at a mock Bark that
# records every push; the real bark-server is checked for health, registration
# and a sandbox exposure budget.
#
# Run (needs the files to be tracked by git, staging is enough):
#   nix build -L --impure -f modules/system/server/bark/_tests/vm.nix
{
  flake ? builtins.getFlake (toString ../../../../..),
}: let
  inherit (flake) inputs;
  pkgs = import flake.nixosConfigurations.haven.pkgs.path {
    system = "x86_64-linux";
    config.allowUnfree = true;
  };
  inherit (pkgs) lib;

  mod = import ../../../../../lib/mod.nix {inherit lib;} ../../../../.. "modules/system";

  secrets = {
    services_password = "Test-Password-1234";
    ntfy_publish_token = "tk_barktesttoken0000000000000000";
    bark_device_keys = "keyAlpha\\n# retired phone\\nkeyBravo, keyCharlie\\n";
  };

  sopsStub = {config, ...}: {
    options.sops.secrets = lib.mkOption {
      default = {};
      type = lib.types.attrsOf (lib.types.submodule ({name, ...}: {
        freeformType = lib.types.attrsOf lib.types.anything;
        options.path = lib.mkOption {
          type = lib.types.str;
          default = "/run/secrets/${name}";
        };
      }));
    };
    config = {
      sops.secrets = lib.mapAttrs (_: _: {}) secrets;
      systemd.tmpfiles.rules =
        ["d /run/secrets 0751 root root -"]
        ++ lib.mapAttrsToList (n: s: "f+ ${s.path} 0400 root root - ${secrets.${n}}") config.sops.secrets;
    };
  };

  mockBark = pkgs.writeText "mock-bark.py" ''
    import http.server, json

    class Handler(http.server.BaseHTTPRequestHandler):
        def do_POST(self):
            body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
            with open("/run/mock-bark.jsonl", "a") as f:
                f.write(json.dumps(body) + "\n")
            data = [{"code": 200, "device_key": k} for k in body["device_keys"]]
            reply = json.dumps({"code": 200, "data": data}).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(reply)

        def log_message(self, *args):
            pass

    http.server.HTTPServer(("127.0.0.1", 18087), Handler).serve_forever()
  '';
in
  pkgs.testers.runNixOSTest {
    name = "server-bark";

    node = {
      specialArgs = {inherit inputs mod;};
      pkgsReadOnly = false;
    };

    nodes.server = {pkgs, ...}: {
      imports =
        mod "server"
        ++ [
          ../../../../../configurations/hosts/custom-values.nix
          sopsStub
        ];

      virtualisation.memorySize = 2048;
      networking.nftables.enable = true;
      environment.systemPackages = with pkgs; [curl jq];

      server = {
        enable = true;
        arr.enable = false;
        firewall = {
          interfaces = ["eth1"];
          allowedSources.ipv4 = ["192.168.1.0/24"];
        };
        notify = {
          enable = true;
          upstreamBaseUrl = null;
        };
        bark.enable = true;
      };

      systemd.services = {
        mock-bark = {
          wantedBy = ["multi-user.target"];
          before = ["bark-bridge.service"];
          serviceConfig.ExecStart = "${pkgs.python3}/bin/python3 ${mockBark}";
        };
        bark-bridge.environment.BARK_URL = lib.mkForce "http://127.0.0.1:18087";
      };
    };

    testScript = ''
      import json

      def pushes():
          out = server.succeed("cat /run/mock-bark.jsonl 2>/dev/null || true")
          return [json.loads(l) for l in out.splitlines() if l.strip()]

      def wait_pushes(n):
          server.wait_until_succeeds(f"test $(wc -l < /run/mock-bark.jsonl) -ge {n}", timeout=90)
          return pushes()

      start_all()
      server.wait_for_unit("multi-user.target")
      for unit in ["ntfy-sh.service", "bark-server.service", "mock-bark.service", "bark-bridge.service"]:
          server.wait_for_unit(unit)
      server.wait_until_succeeds("journalctl -u bark-bridge | grep -q 'subscribed to alerts,media'")

      with subtest("bark-server: health, registration, hardening"):
          server.wait_until_succeeds("curl -sf http://127.0.0.1:8087/healthz")
          key = server.succeed(
              "curl -sf -X POST -d 'devicetoken=0000aaaa' http://127.0.0.1:8087/register | jq -er .data.device_key"
          ).strip()
          server.succeed(f"curl -sf http://127.0.0.1:8087/register/{key}")
          # Registrations live in the DynamicUser state directory
          server.succeed("test -s /var/lib/private/bark-server/bark.db")
          for unit in ["bark-server", "bark-bridge"]:
              score = server.succeed(
                  f"systemd-analyze security --no-pager {unit}.service | tail -1 | grep -oE '[0-9]+\\.[0-9]+' | head -1"
              ).strip()
              print(f"exposure {unit}: {score}")
              assert float(score) <= 3.0, f"{unit} exposure {score} too high"

      with subtest("bridge: alert with title, tags and high priority"):
          server.succeed("ntfy-ctl send alerts 'Disk almost full' 'Haven Storage' 'warning,floppy_disk' high")
          p = wait_pushes(1)[0]
          assert p["title"] == "⚠️💾 Haven Storage", p
          assert p["body"] == "Disk almost full", p
          assert p["group"] == "alerts", p
          assert p["level"] == "timeSensitive", p
          assert p["device_keys"] == ["keyAlpha", "keyBravo", "keyCharlie"], p

      with subtest("bridge: media message without title, click url, default priority"):
          server.succeed(
              "curl -sf -H 'Authorization: Bearer ${secrets.ntfy_publish_token}' -H 'Click: https://example.test/x' "
              "-d 'Episode downloaded' http://127.0.0.1:2586/media"
          )
          p = wait_pushes(2)[1]
          assert p["title"] == "media", p
          assert p["level"] == "active", p
          assert p["url"] == "https://example.test/x", p

      with subtest("bridge: messages published while it is down are caught up exactly once"):
          server.succeed("systemctl stop bark-bridge.service")
          server.succeed("ntfy-ctl send alerts 'while down' 'Missed' bell default")
          server.succeed("systemctl start bark-bridge.service")
          p = wait_pushes(3)
          assert p[2]["title"] == "🔔 Missed", p[2]
          server.succeed("systemctl restart bark-bridge.service")
          server.wait_until_succeeds("journalctl -u bark-bridge | grep -c 'subscribed to' | grep -q 3")
          server.succeed("sleep 3")
          assert len(pushes()) == 3, "restart re-sent old messages"

      with subtest("bridge: Bark outage delays delivery instead of dropping it"):
          server.succeed("systemctl stop mock-bark.service")
          server.succeed("ntfy-ctl send alerts 'during outage' 'Outage' x high")
          server.wait_until_succeeds("journalctl -u bark-bridge | grep -q 'bark-server unreachable'", timeout=60)
          server.succeed("systemctl start mock-bark.service")
          p = wait_pushes(4)
          assert p[3]["title"] == "❌ Outage", p[3]
          server.succeed("sleep 5")
          assert len(pushes()) == 4, "outage message delivered more than once"

      with subtest("bark-ctl"):
          server.succeed("bark-ctl check")
          server.succeed("bark-ctl help")
    '';
  }
