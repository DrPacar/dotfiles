{
  config,
  inputs,
  pkgs,
  lib,
  ...
}: let
  hostName = config.networking.hostName;

  listYamlFiles = dir:
    if builtins.pathExists dir
    then let
      entries = builtins.readDir dir;
      yamlNames = lib.filter (
        name: entries.${name} == "regular" && lib.hasSuffix ".yaml" name
      ) (builtins.attrNames entries);
    in
      map (name: dir + "/${name}") yamlNames
    else [];

  commonFiles = listYamlFiles ../../secrets/common;
  hostFiles = listYamlFiles ../../secrets/hosts/${hostName};

  extractKeys = file: let
    content = builtins.readFile file;
    lines = lib.splitString "\n" content;
    extractKey = line: let
      m = builtins.match "^([a-zA-Z0-9_-]+):.*" line;
    in
      if m != null && (builtins.head m) != "sops"
      then builtins.head m
      else null;
  in
    builtins.filter (x: x != null) (map extractKey lines);

  mkSecretEntry = file: name: {
    inherit name;
    value = {
      sopsFile = file;
      group = lib.mkDefault "wheel";
      mode = lib.mkDefault "0440";
    };
  };

  allSecrets = builtins.listToAttrs (
    lib.concatMap (file: map (mkSecretEntry file) (extractKeys file)) (commonFiles ++ hostFiles)
  );
in {
  imports = [
    inputs.sops-nix.nixosModules.sops
  ];

  sops = {
    defaultSopsFormat = "yaml";
    # Prefer the machine's SSH host key when OpenSSH is enabled so servers decrypt
    # secrets at boot independently of /home/luka; fall back to user age key elsewhere.
    age.keyFile = lib.mkDefault (
      if config.services.openssh.enable
      then null
      else "/home/luka/.config/sops/age/keys.txt"
    );

    secrets = allSecrets;
  };

  environment.systemPackages = with pkgs; [
    sops
    age
  ];
}
