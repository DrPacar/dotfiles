{pkgs, ...}: {
  programs.neovim = {
    extraPackages = with pkgs; [
      wl-clipboard

      # Language servers
      tinymist
      texlab
      lua-language-server
      jdt-language-server

      # Formatters
      stylua
      typstyle
      google-java-format
    ];

    plugins = with pkgs.vimPlugins;
      nvim-treesitter.withAllGrammars.passthru.dependencies
      ++ [
        typst-vim
        vimtex
      ];
  };
}
