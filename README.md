<h1 align="center">❄️ dotfiles</h1>

<p align="center">My NixOS and Home Manager configuration for a desktop, a laptop and a home server.</p>

<p align="center">
  <a href="https://github.com/DrPacar/dotfiles/actions/workflows/ci.yaml"><img src="https://github.com/DrPacar/dotfiles/actions/workflows/ci.yaml/badge.svg" alt="CI"></a>
  <a href="https://nixos.org"><img src="https://img.shields.io/badge/NixOS-unstable%20%7C%2026.11-5277C3?logo=nixos&logoColor=white" alt="NixOS unstable and 26.11"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green" alt="License: MIT"></a>
</p>

## 🖥️ Hosts

| Host | Machine | Role | Channel |
| --- | --- | --- | --- |
| **lighthouse** | Desktop · Intel, Radeon RX 6600 | Daily driver: Hyprland, gaming, development | unstable |
| **raindrop** | Laptop · Intel | Hyprland on the go | unstable |
| **haven** | Lenovo ThinkCentre M720q · i3-8100T | Headless home server | 26.11 stable |

haven runs about 25 services: media (Jellyfin and the *arr stack behind a VPN), photos (Immich), documents (Paperless-ngx), passwords (Vaultwarden), DNS (AdGuard Home), file shares (Samba) and monitoring (Uptime Kuma, Beszel, ntfy alerts).

## 📁 Layout

```text
configurations/
├── hosts/      per-host system config (hardware, disks, users)
└── home/       per-host Home Manager entry points
modules/
├── system/     NixOS modules (desktop, network, server services, …)
├── home/       Home Manager modules (shell, editor, browsers, apps, …)
└── flake/      formatter, checks and dev shell
lib/mod.nix     imports whole module directories by name
secrets/        sops-encrypted secrets, per host
```

Hosts pick modules by directory name, e.g. `"server"` imports everything under `modules/system/server/`. Files and folders starting with `_` are skipped.

## 🚀 Usage

```sh
nh os switch       # build and activate the current host
nix fmt            # format everything
nix flake check    # lint, evaluate every host and run the server VM test
nix develop        # dev shell with pre-commit hooks
```

## 🔄 How changes reach haven

```mermaid
flowchart LR
    push[Push to main] --> ci{CI}
    update[Weekly flake update PR] --> ci
    ci -- lint, eval, build and VM test pass --> deploy[deploy branch]
    ci -- something fails --> stop[Nothing changes]
    deploy --> haven[haven: nh os switch]
```

haven only pulls the `deploy` branch, which CI moves forward after every green run. Builds are cached on Cachix, so haven downloads them instead of compiling.

## 📄 License

[MIT](LICENSE)
