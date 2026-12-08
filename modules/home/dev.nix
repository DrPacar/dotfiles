{pkgs, ...}: {
  home.packages = with pkgs; [
    # Python: pip cannot install into the read-only Nix Python, so projects
    # use uv with a per-project .venv (pick it as interpreter in PyCharm).
    python3
    uv

    # Java 21 with JavaFX
    (jdk21.override {enableJavaFX = true;})

    # Go & Rust (not needed at the moment)
    # go
    # rustup

    # Compilation tools
    gnumake
    gcc
    pkg-config
  ];

  # uv's downloaded Pythons are generic Linux builds; use the Nix one instead
  home.sessionVariables.UV_PYTHON_DOWNLOADS = "never";
}
