{pkgs, ...}: {
  xdg.configFile."nvim/lua".source = ./lua;

  programs.neovim = {
    enable = true;
    defaultEditor = true;
    viAlias = true;
    vimAlias = true;
    withRuby = false;
    withPython3 = false;

    # Kept small so headless hosts stay lean; the workstation module adds
    # language servers, formatters and all treesitter grammars.
    extraPackages = with pkgs; [
      ripgrep
      fd
      fzf

      nil
      alejandra
    ];

    plugins = with pkgs.vimPlugins; [
      # Theme & UI
      tokyonight-nvim
      lualine-nvim
      which-key-nvim
      mini-nvim

      # Navigation & File management
      telescope-nvim
      telescope-fzf-native-nvim
      yazi-nvim

      # Treesitter Syntax Highlighting & Sticky Headers
      (nvim-treesitter.withPlugins (g:
        with g; [
          bash
          diff
          fish
          git_rebase
          gitcommit
          json
          lua
          markdown
          markdown_inline
          nix
          toml
          vim
          vimdoc
          yaml
        ]))
      nvim-treesitter-context

      # Git Integration
      gitsigns-nvim

      # LSP, Completion & Formatting
      nvim-lspconfig
      blink-cmp
      conform-nvim
    ];

    initLua = ''
      require("options")
      require("keymaps")
      require("autocmds")
      require("theme")
      require("treesitter")
      require("plugins")
      require("lsp")
    '';
  };
}
