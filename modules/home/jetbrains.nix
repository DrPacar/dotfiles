{pkgs, ...}: {
  home.packages = with pkgs; let
    customVmOpts = writeText "jetbrains.vmoptions" ''
      -Xms256m
      -Xmx2048m
      -XX:ReservedCodeCacheSize=512m
      -XX:+IgnoreUnrecognizedVMOptions
      -XX:+UseG1GC
      -XX:SoftRefLRUPolicyMSPerMB=50
      -XX:CICompilerCount=2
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
    (wrapJetbrains jetbrains.idea "IDEA_VM_OPTIONS")
    (wrapJetbrains jetbrains.pycharm "PYCHARM_VM_OPTIONS")
    (wrapJetbrains jetbrains.datagrip "DATAGRIP_VM_OPTIONS")
  ];

  # IdeaVim config mirroring the Neovim keymaps
  home.file.".ideavimrc".source = ./ideavimrc;

  home.sessionVariables = {
    _JAVA_AWT_WM_NONREPARENTING = "1";
  };
}
