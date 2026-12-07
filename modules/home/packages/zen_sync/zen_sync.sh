#!/usr/bin/env bash
# Rebuilds the system and makes Zen pick up the declarative profile
# (containers, spaces, pins, mods). Zen rewrites those files itself, so they
# only take effect when Home Manager applies them while Zen is closed and
# after Zen has initialised the profile once; hence the two launches.
set -euo pipefail

profile_root="$HOME/.config/zen"
profile_dir="$profile_root/default"
hm_service="home-manager-$USER.service"

switch=true

usage() {
	cat <<EOF
Usage: zen-sync [options]

Rebuild the system and re-apply Zen's declarative profile.

Options:
  -n, --no-switch  skip 'nh os switch' (the configuration is already active)
  -h, --help       show this help
EOF
}

step() { printf '\n\033[1;34m==> [%s/4] %s\033[0m\n' "$1" "$2"; }
info() { printf '    %s\n' "$*"; }
die() {
	printf '\033[1;31merror:\033[0m %s\n' "$*" >&2
	exit 1
}

# Zen keeps a lock symlink in the profile that points to "<ip>:+<pid>"
# while it runs; a stale one after a crash points to a dead pid.
zen_running() {
	local target pid
	target="$(readlink "$profile_dir/lock" 2>/dev/null)" || return 1
	pid="${target##*+}"
	[[ $pid =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null
}

# Home Manager refuses to replace a managed file when an old .backup of it
# is still around, which would abort the activation.
remove_backups() {
	find "$profile_root" -type f -name '*.backup' -print -delete |
		sed 's/^/    removed /'
}

launch_and_wait() {
	info "$1"
	zen-beta >/dev/null 2>&1 || true
	if zen_running; then
		die "Zen is still running; close every window and run zen-sync -n"
	fi
}

while (($#)); do
	case $1 in
	-n | --no-switch) switch=false ;;
	-h | --help)
		usage
		exit 0
		;;
	*)
		usage >&2
		exit 2
		;;
	esac
	shift
done

command -v zen-beta >/dev/null || die "zen-beta is not installed"
zen_running && die "Zen is running; close it first"

step 1 "Rebuilding the system"
remove_backups
if $switch; then
	nh os switch
else
	info "skipped (--no-switch)"
fi

step 2 "First launch: let Zen initialise the profile"
launch_and_wait "Close Zen normally once it has finished loading."

step 3 "Second launch: let Zen settle its session files"
launch_and_wait "Close Zen normally again."

step 4 "Re-applying containers, spaces and pins"
remove_backups
sudo systemctl restart "$hm_service"
systemctl is-active --quiet "$hm_service" ||
	die "$hm_service failed; see: journalctl -u $hm_service -e"

printf '\n\033[1;32mZen is up to date.\033[0m\n'
