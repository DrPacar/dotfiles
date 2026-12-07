_: {
  programs.direnv = {
    enable = true;
    nix-direnv.enable = true;
    enableFishIntegration = true;
    config.global.warn_timeout = "0s";

    # `use nix_ld` in an .envrc exposes the nix-ld libraries to that project
    # only (pip wheels like numpy), instead of to every program in the shell.
    stdlib = ''
      use_nix_ld() {
        local lib=/run/current-system/sw/share/nix-ld/lib
        if [[ ! -d $lib ]]; then
          log_error "nix-ld is not enabled on this host"
          return 1
        fi
        path_add LD_LIBRARY_PATH "$lib"
      }
    '';
  };
}
