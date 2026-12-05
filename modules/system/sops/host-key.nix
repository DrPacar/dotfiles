# Per-host sops identity sealed by the TPM.
#
# The host's age identity is a post-quantum hybrid key (ML-KEM-768 + X25519)
# that only exists on disk as a systemd credential encrypted with the TPM2 and
# the host credential secret (/var/lib/systemd/credential.secret). It cannot be
# decrypted on any other machine or from a copied disk, and the plaintext only
# ever lives in the non-swappable credential mount of sops-install-secrets.
#
# Set up on the host itself:
#   sudo sops-host-key init      # generate + seal, prints the age1pq1… recipient
# then add the recipient to .sops.yaml and run `sops updatekeys` on the files.
{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkEnableOption mkIf mkOption types;
  cfg = config.sopsHostKey;

  credentialName = "age-key";
  unit = "sops-install-secrets";
  # Hard-coded secretsMountPoint of sops-nix (manifest-for.nix)
  ageKeysCopy = "/run/secrets.d/age-keys.txt";

  sopsHostKeyCli = pkgs.writeShellApplication {
    name = "sops-host-key";
    runtimeInputs = with pkgs; [age coreutils systemd];
    text = ''
      export CREDENTIAL_FILE=${lib.escapeShellArg cfg.credentialFile}
      export CREDENTIAL_NAME=${credentialName}
      export TPM2_PCRS=${lib.escapeShellArg cfg.tpm2Pcrs}
      export SOPS_UNIT=${unit}.service
      exec ${pkgs.bash}/bin/bash ${./scripts/sops-host-key.sh} "$@"
    '';
  };
in {
  options.sopsHostKey = {
    enable = mkEnableOption "a TPM-sealed, post-quantum per-host age identity for sops-nix";

    credentialFile = mkOption {
      type = types.str;
      default = "/var/lib/sops-nix/age-key.cred";
      description = "systemd credential (sealed with host key + TPM2) holding the host's age identity.";
    };

    tpm2Pcrs = mkOption {
      type = types.str;
      default = "";
      example = "7";
      description = ''
        TPM2 PCRs the credential is bound to (systemd-creds --tpm2-pcrs). Empty binds
        it to the TPM only, so firmware updates or Secure Boot changes cannot lock the
        host out of its secrets. Changing this requires re-sealing (`sops-host-key reseal`).
      '';
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = lib.hasPrefix "/" cfg.credentialFile && !(lib.hasPrefix "/nix/store" cfg.credentialFile);
        message = "sopsHostKey.credentialFile must be an absolute path outside the Nix store.";
      }
    ];

    sops = {
      # Decrypt inside a systemd unit so the identity can come from an encrypted credential
      useSystemdActivation = true;
      age = {
        keyFile = "/run/credentials/${unit}.service/${credentialName}";
        # The sealed key is the only identity; host SSH keys must not decrypt anything
        sshKeyPaths = [];
      };
      gnupg.sshKeyPaths = [];
    };

    systemd.services.${unit} = {
      serviceConfig = {
        LoadCredentialEncrypted = "${credentialName}:${cfg.credentialFile}";
        # Go inactive once done so systemd tears down the plaintext credential mount
        # (switches still re-run it: sysinit-reactivation.target requires the unit)
        RemainAfterExit = lib.mkForce false;
        # sops-install-secrets copies every identity into age-keys.txt and leaves it there
        ExecStartPost = "${pkgs.coreutils}/bin/rm -f ${ageKeysCopy}";
        ExecStopPost = "${pkgs.coreutils}/bin/rm -f ${ageKeysCopy}";
      };
      # The credential mount belongs to the unit itself; only the sealed file must be mounted
      unitConfig.RequiresMountsFor = lib.mkForce [cfg.credentialFile];
    };

    systemd.tmpfiles.rules = ["d ${dirOf cfg.credentialFile} 0700 root root -"];

    environment.systemPackages = [sopsHostKeyCli];
  };
}
