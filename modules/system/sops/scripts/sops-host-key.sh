#!/usr/bin/env bash
# Manage the TPM-sealed per-host sops age identity.
# Environment (set by the Nix wrapper): CREDENTIAL_FILE, CREDENTIAL_NAME, TPM2_PCRS, SOPS_UNIT
set -euo pipefail
umask 077

usage() {
	cat <<EOF
Usage: sops-host-key <command>

  init      Generate a post-quantum age identity and seal it with host key + TPM2
            (refuses to overwrite an existing credential). Prints the recipient.
  pubkey    Print the age1pq1… recipient to put into .sops.yaml.
  status    Show where the credential lives and whether it can be unsealed.
  reseal    Re-encrypt the existing identity (e.g. after changing tpm2Pcrs).
EOF
}

require_root() {
	if [[ $EUID -ne 0 ]]; then
		echo "sops-host-key: must run as root" >&2
		exit 1
	fi
}

seal() {
	# reads the identity from stdin, writes the sealed credential atomically
	local tmp
	tmp="$(mktemp "$(dirname "$CREDENTIAL_FILE")/.age-key.XXXXXX")"
	systemd-creds encrypt --name="$CREDENTIAL_NAME" --with-key=host+tpm2 \
		--tpm2-pcrs="$TPM2_PCRS" - "$tmp"
	chmod 0600 "$tmp"
	mv -f "$tmp" "$CREDENTIAL_FILE"
}

unseal() {
	systemd-creds decrypt --name="$CREDENTIAL_NAME" "$CREDENTIAL_FILE" -
}

pubkey() {
	unseal | age-keygen -y
}

cmd="${1:-}"
case "$cmd" in
init)
	require_root
	if [[ -e $CREDENTIAL_FILE ]]; then
		echo "sops-host-key: $CREDENTIAL_FILE already exists; refusing to replace the host identity" >&2
		exit 1
	fi
	# "partial" (e.g. no firmware event log in VMs) is fine; sealing needs the device only
	if [[ ! -c /dev/tpmrm0 ]]; then
		systemd-analyze has-tpm2 >&2 || true
		echo "sops-host-key: no usable TPM2 found (/dev/tpmrm0 missing)" >&2
		exit 1
	fi
	mkdir -p "$(dirname "$CREDENTIAL_FILE")"
	chmod 0700 "$(dirname "$CREDENTIAL_FILE")"
	# The plaintext identity only ever travels through this pipe
	age-keygen -pq 2>/dev/null | seal
	echo "Sealed new host identity at $CREDENTIAL_FILE. Recipient for .sops.yaml:" >&2
	pubkey
	;;
pubkey)
	require_root
	pubkey
	;;
status)
	require_root
	echo "credential: $CREDENTIAL_FILE"
	echo "tpm2 pcrs:  ${TPM2_PCRS:-<none>}"
	if [[ ! -e $CREDENTIAL_FILE ]]; then
		echo "state:      missing (run 'sops-host-key init')"
		exit 1
	fi
	if recipient="$(pubkey)"; then
		echo "state:      unsealable"
		echo "recipient:  ${recipient:0:24}…${recipient: -8}"
	else
		echo "state:      UNSEALING FAILED"
		exit 1
	fi
	systemctl --no-pager --lines=0 status "$SOPS_UNIT" || true
	;;
reseal)
	require_root
	unseal | seal
	echo "Re-sealed $CREDENTIAL_FILE (pcrs: ${TPM2_PCRS:-<none>})" >&2
	;;
-h | --help | help | "")
	usage
	;;
*)
	usage >&2
	exit 1
	;;
esac
