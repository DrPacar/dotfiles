#!/usr/bin/env bash
set -euo pipefail

# =============================================================================
# Server Stack: Unified Post-Switch Health Verification CLI (`server-check`)
# =============================================================================
#
# Purpose:
#   Verifies zero failed systemd units, checks root/storage headroom, and
#   executes all declaratively registered subsystem health checks from
#   SERVER_CHECKS_FILE in sequence.
#
# Execution Context:
#   Run manually or right after `nh os switch`: `server-check [--brief]`
# =============================================================================

: "${SERVER_CHECKS_FILE:=}"
CHECK_STORAGE_PATHS="${CHECK_STORAGE_PATHS:-/}"

export PATH="${PATH:+$PATH:}/run/current-system/sw/bin"

BRIEF=0
for arg in "$@"; do
	case "$arg" in
	--brief | -b | -q)
		BRIEF=1
		;;
	-h | --help)
		cat <<'EOF'
Usage: server-check [--brief]

Runs systemd failed-units, storage headroom, and all registered server
subsystem health checks in sequence.

Options:
  -b, --brief   Hide individual sub-test output; show pass/fail summary only
EOF
		exit 0
		;;
	esac
done

SUDO=""
if [ "$EUID" -ne 0 ] && command -v sudo >/dev/null 2>&1; then
	if sudo -n true 2>/dev/null; then
		SUDO="sudo"
	fi
fi

if [ -t 1 ]; then
	BOLD="\033[1m"
	GREEN="\033[0;32m"
	RED="\033[0;31m"
	YELLOW="\033[0;33m"
	CYAN="\033[0;36m"
	RESET="\033[0m"
else
	BOLD=""
	GREEN=""
	RED=""
	YELLOW=""
	CYAN=""
	RESET=""
fi

PASS_COUNT=0
FAIL_COUNT=0
SKIP_COUNT=0
RESULTS=()

record_result() {
	local name="$1"
	local state="$2"
	local detail="${3:-}"
	case "$state" in
	PASS)
		PASS_COUNT=$((PASS_COUNT + 1))
		RESULTS+=("${GREEN}[PASS]${RESET} ${name}${detail:+ (${detail})}")
		;;
	FAIL)
		FAIL_COUNT=$((FAIL_COUNT + 1))
		RESULTS+=("${RED}[FAIL]${RESET} ${name}${detail:+ (${detail})}")
		;;
	SKIP)
		SKIP_COUNT=$((SKIP_COUNT + 1))
		RESULTS+=("${YELLOW}[SKIP]${RESET} ${name}${detail:+ (${detail})}")
		;;
	esac
}

# Invoked dynamically via run_registered_check
# shellcheck disable=SC2329
run_suite() {
	local title="$1"
	shift
	local rc=0

	if [ "$BRIEF" -eq 0 ]; then
		echo -e "\n${BOLD}${CYAN}>>> ${title}${RESET}"
		"$@" || rc=$?
	else
		local out
		out=$("$@" 2>&1) || rc=$?
		if [ "$rc" -ne 0 ]; then
			echo -e "\n${BOLD}${RED}>>> ${title} (FAILED)${RESET}"
			echo "$out"
		fi
	fi

	if [ "$rc" -eq 0 ]; then
		record_result "$title" "PASS"
	else
		record_result "$title" "FAIL" "exit ${rc}"
	fi
}

# Invoked by generated lines inside SERVER_CHECKS_FILE
# shellcheck disable=SC2329
run_registered_check() {
	local label="$1"
	local needs_root="$2"
	local require_root="$3"
	shift 3

	if [ "$require_root" -eq 1 ] && [ "$EUID" -ne 0 ] && [ -z "$SUDO" ]; then
		record_result "$label" "SKIP" "requires root/sudo"
		return
	fi

	if [ "$needs_root" -eq 1 ] && [ "$EUID" -ne 0 ] && [ -n "$SUDO" ]; then
		run_suite "$label" "$SUDO" "$@"
	else
		run_suite "$label" "$@"
	fi
}

echo -e "${BOLD}${CYAN}=== Server Stack Verification ($(hostname)) ===${RESET}"

# 1. Systemd Failed Units
FAILED_UNITS=$(systemctl --failed --plain --no-legend 2>/dev/null || true)
if [ -z "$FAILED_UNITS" ]; then
	record_result "systemd failed units" "PASS" "0 failed"
else
	echo -e "\n${RED}[FAIL] Failed systemd units detected:${RESET}"
	echo "$FAILED_UNITS"
	record_result "systemd failed units" "FAIL" "see above"
fi

# 2. Storage Headroom
read -ra STORAGE_PATHS <<<"$CHECK_STORAGE_PATHS"
STORAGE_FAIL=0
STORAGE_NOTES=()
for mount_path in "${STORAGE_PATHS[@]}"; do
	if [ -d "$mount_path" ]; then
		PCT=$(df -P "$mount_path" 2>/dev/null | awk 'NR==2 {gsub("%",""); print $5}' || echo 0)
		AVAIL=$(df -h --output=avail "$mount_path" 2>/dev/null | awk 'NR==2 {print $1}' || echo "?")
		STORAGE_NOTES+=("${mount_path}=${PCT}% (${AVAIL} free)")
		if [[ $PCT =~ ^[0-9]+$ ]] && [ "$PCT" -ge 95 ]; then
			STORAGE_FAIL=1
		fi
	else
		STORAGE_NOTES+=("${mount_path}=missing")
		STORAGE_FAIL=1
	fi
done
if [ "$STORAGE_FAIL" -eq 0 ]; then
	record_result "storage headroom" "PASS" "${STORAGE_NOTES[*]}"
else
	record_result "storage headroom" "FAIL" "${STORAGE_NOTES[*]}"
fi

# 3. Registered Subsystem Self-Tests
if [ -n "$SERVER_CHECKS_FILE" ] && [ -r "$SERVER_CHECKS_FILE" ]; then
	# shellcheck disable=SC1090
	source "$SERVER_CHECKS_FILE"
fi

echo -e "\n${BOLD}${CYAN}=== Summary ===${RESET}"
for line in "${RESULTS[@]}"; do
	echo -e "  $line"
done

echo -e "${BOLD}${CYAN}===============${RESET}"
if [ "$FAIL_COUNT" -eq 0 ] && [ "$SKIP_COUNT" -eq 0 ]; then
	echo -e "${GREEN}${BOLD}ALL SERVER CHECKS PASSED (${PASS_COUNT}/${PASS_COUNT})${RESET}"
	exit 0
elif [ "$FAIL_COUNT" -eq 0 ]; then
	echo -e "${YELLOW}${BOLD}PASSED WITH ${SKIP_COUNT} SKIPPED (${PASS_COUNT} passed)${RESET}"
	exit 0
else
	echo -e "${RED}${BOLD}SERVER CHECK FAILED (${FAIL_COUNT} failed, ${PASS_COUNT} passed, ${SKIP_COUNT} skipped)${RESET}"
	exit 1
fi
