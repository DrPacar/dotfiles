{pkgs, ...}: {
  # Google's terminal agent, run as `agy`
  home.packages = [pkgs.antigravity-cli];
}
