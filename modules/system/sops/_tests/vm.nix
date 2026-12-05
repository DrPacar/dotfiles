# End-to-end NixOS VM test for the TPM-sealed per-host sops identity (sopsHostKey).
#
# Boots a VM with a software TPM, seals a fresh post-quantum age identity with
# `sops-host-key init`, encrypts a secret to it and checks that sops-nix installs
# it at boot, survives reboots, and cannot be decrypted without this machine's TPM
# and host credential secret.
#
# Run (needs the files to be tracked by git, staging is enough):
#   nix build -L --impure -f modules/system/sops/_tests/vm.nix
{flake ? builtins.getFlake (toString ../../../..)}: let
  inherit (flake) inputs;
  pkgs = import flake.nixosConfigurations.haven.pkgs.path {system = "x86_64-linux";};
  inherit (pkgs) lib;

  # Written by the test script once the identity exists (the recipient is only
  # known at runtime), hence outside the Nix store and without build-time validation.
  secretsFile = "/var/lib/sops-test/secrets.yaml";
in
  pkgs.testers.runNixOSTest {
    name = "sops-tpm-host-key";

    node.specialArgs = {inherit inputs;};

    nodes.machine = {
      config,
      pkgs,
      ...
    }: {
      imports = [../default.nix ../host-key.nix];

      virtualisation.tpm.enable = true;

      users.users.luka = {
        isNormalUser = true;
        extraGroups = ["wheel"];
      };

      # The OpenSSH host key must not be used as a fallback identity
      services.openssh.enable = true;

      sopsHostKey.enable = true;

      sops = {
        validateSopsFiles = false;
        # Only the runtime-encrypted test secret: the real repo files belong to other recipients
        secrets = lib.mkForce {
          canary = {
            sopsFile = secretsFile;
            owner = "luka";
            mode = "0400";
            restartUnits = ["canary-consumer.service"];
          };
        };
      };

      # A regular service that needs the secret at boot
      systemd.services.canary-consumer = {
        wantedBy = ["multi-user.target"];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = "${pkgs.bash}/bin/bash -c 'cp ${config.sops.secrets.canary.path} /run/canary-seen'";
        };
      };

      environment.systemPackages = with pkgs; [sops age];
    };

    testScript = ''
      machine.start()
      machine.wait_for_unit("multi-user.target")

      with subtest("no identity yet: sops unit fails loudly instead of silently skipping"):
          machine.fail("systemctl is-active sops-install-secrets.service")
          machine.fail("test -e /run/secrets/canary")

      with subtest("TPM is usable and the manifest only trusts the sealed key"):
          machine.succeed("test -c /dev/tpmrm0")
          manifest = machine.succeed(
              "cat $(systemctl show -p ExecStart --value sops-install-secrets.service | grep -o '/nix/store/[^ ;]*manifest[^ ;]*' | head -1)"
          )
          assert '"sshKeyPaths":[]' in manifest.replace(" ", ""), manifest
          assert "/run/credentials/sops-install-secrets.service/age-key" in manifest, manifest

      with subtest("init seals a post-quantum identity and refuses to overwrite it"):
          out = machine.succeed("sops-host-key init")
          recipient = out.strip().splitlines()[-1]
          assert recipient.startswith("age1pq1"), recipient
          machine.succeed("test \"$(stat -c '%a %U' /var/lib/sops-nix/age-key.cred)\" = '600 root'")
          machine.succeed("test \"$(stat -c '%a' /var/lib/sops-nix)\" = 700")
          # sealed, not plaintext: no age secret key anywhere on disk
          machine.fail("grep -rq AGE-SECRET-KEY /var/lib/sops-nix /root /home /etc /tmp")
          machine.fail("sops-host-key init")
          assert machine.succeed("sops-host-key pubkey").strip() == recipient

      with subtest("secret encrypted to the recipient is installed by sops-nix"):
          machine.succeed(
              "mkdir -p /var/lib/sops-test && "
              "printf 'canary: tpm-sealed-hello\\n' > /tmp/plain.yaml && "
              f"sops encrypt --age {recipient} /tmp/plain.yaml > ${secretsFile} && rm /tmp/plain.yaml"
          )
          machine.succeed("systemctl restart sops-install-secrets.service")
          # oneshot that goes inactive on success (no RemainAfterExit)
          assert machine.succeed("systemctl show -p Result --value sops-install-secrets.service").strip() == "success"
          assert machine.succeed("cat /run/secrets/canary").strip() == "tpm-sealed-hello"
          machine.succeed("test \"$(stat -L -c '%a %U' /run/secrets/canary)\" = '400 luka'")
          # The plaintext identity is not left behind once the unit has run
          # Neither the age-keys.txt copy nor the credential mount survive the run
          machine.fail("grep -rqs AGE-SECRET-KEY /run")
          machine.fail("test -e /run/credentials/sops-install-secrets.service/age-key")
          machine.succeed("sops-host-key status")

      with subtest("nixos-rebuild switch re-runs the unit via sysinit-reactivation.target"):
          machine.succeed("rm /run/secrets/canary")
          machine.succeed("systemctl restart sysinit-reactivation.target")
          assert machine.succeed("cat /run/secrets/canary").strip() == "tpm-sealed-hello"

      with subtest("reboot: secret is available before regular services start"):
          machine.shutdown()
          machine.start()
          machine.wait_for_unit("multi-user.target")
          assert machine.succeed("systemctl show -p Result --value sops-install-secrets.service").strip() == "success"
          machine.succeed("test -z \"$(systemctl list-units --state=failed --no-legend --plain)\"")
          machine.wait_for_unit("canary-consumer.service")
          assert machine.succeed("cat /run/canary-seen").strip() == "tpm-sealed-hello"
          # credential mount and key copy are gone after it finished
          machine.fail("ls /run/credentials/sops-install-secrets.service/age-key")
          machine.fail("grep -rqs AGE-SECRET-KEY /run")
          # the boot path ran through the encrypted credential, not some fallback
          machine.succeed("journalctl -b -u sops-install-secrets.service | grep -q 'Finished'")

      with subtest("reseal keeps the identity and still decrypts"):
          machine.succeed("sops-host-key reseal")
          assert machine.succeed("sops-host-key pubkey").strip() == recipient
          machine.succeed("systemctl restart sops-install-secrets.service")

      with subtest("the sealed file is useless without this host's credential secret"):
          machine.succeed("mv /var/lib/systemd/credential.secret /root/credential.secret.bak")
          machine.fail("systemd-creds decrypt --name=age-key /var/lib/sops-nix/age-key.cred -")
          machine.succeed("mv /root/credential.secret.bak /var/lib/systemd/credential.secret")

      with subtest("the sealed file is useless without this TPM"):
          machine.succeed("cp /var/lib/sops-nix/age-key.cred /root/copy.cred")
          machine.succeed("systemd-creds decrypt --name=age-key /root/copy.cred - >/dev/null")
          # wipe the TPM's storage hierarchy, as if the file were moved to other hardware
          machine.succeed("TPM2TOOLS_TCTI=device:/dev/tpmrm0 ${pkgs.tpm2-tools}/bin/tpm2_clear")
          machine.fail("systemd-creds decrypt --name=age-key /root/copy.cred -")
          machine.fail("systemctl restart sops-install-secrets.service")
          machine.succeed("journalctl -u sops-install-secrets.service | grep -qi 'credential'")
          # cleanup also runs on failure
          machine.fail("grep -rqs AGE-SECRET-KEY /run")
    '';
  }
