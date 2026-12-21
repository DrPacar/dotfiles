{pkgs, ...}: {
  home.packages =
    with pkgs;
    let
      customVmOpts = writeText "jetbrains.vmoptions" ''
        -Xms256m
        -Xmx4096m
        -XX:ReservedCodeCacheSize=512m
        -XX:+IgnoreUnrecognizedVMOptions
        -XX:+UseG1GC
        -XX:SoftRefLRUPolicyMSPerMB=50
        -XX:+HeapDumpOnOutOfMemoryError
        -XX:-OmitStackTraceInFastThrow
        -Dawt.toolkit.name=XToolkit
      '';

      wrapJetbrains = pkg: envVar:
        symlinkJoin {
          name = "${pkg.pname or pkg.name}-xwayland";
          paths = [pkg];
          buildInputs = [makeWrapper];
          postBuild = ''
            wrapProgram $out/bin/${pkg.meta.mainProgram} \
              --set ${envVar} "${customVmOpts}" \
              --prefix LD_LIBRARY_PATH : "/run/current-system/sw/share/nix-ld/lib"
          '';
        };
    in [
      (wrapJetbrains intellij-idea "IDEA_VM_OPTIONS")
      (wrapJetbrains pycharm "PYCHARM_VM_OPTIONS")
      (wrapJetbrains datagrip "DATAGRIP_VM_OPTIONS")
    ];

  # IdeaVim config mirroring the Neovim keymaps
  home.file.".ideavimrc".source = ./ideavimrc;

  home.sessionVariables = {
    _JAVA_AWT_WM_NONREPARENTING = "1";
  };
}
