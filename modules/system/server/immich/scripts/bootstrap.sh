#!/usr/bin/env bash
set -euo pipefail

: "${IMMICH_LOCAL_URL:?IMMICH_LOCAL_URL environment variable is required}"
: "${IMMICH_ADMIN_NAME:?IMMICH_ADMIN_NAME environment variable is required}"

config_url="${IMMICH_LOCAL_URL}/api/server/config"

# Wait for Immich NestJS API to bind and respond
for _ in $(seq 1 60); do
	if curl -fsS -m 3 "$config_url" >/dev/null 2>&1; then
		break
	fi
	sleep 1
done

server_cfg=$(curl -fsS -m 5 "$config_url")
is_initialized=$(printf '%s' "$server_cfg" | jq -r '.isInitialized')

if [ "$is_initialized" = "true" ]; then
	echo "Immich is already initialized; skipping admin bootstrap."
	exit 0
fi

cred_dir="${CREDENTIALS_DIRECTORY:-}"
if [ -n "$cred_dir" ] && [ -r "${cred_dir}/admin_password" ]; then
	admin_password=$(tr -d '\r\n' <"${cred_dir}/admin_password")
else
	echo "Error: admin_password credential is not available." >&2
	exit 1
fi

if [ -n "$cred_dir" ] && [ -r "${cred_dir}/admin_email" ]; then
	admin_email=$(tr -d '\r\n' <"${cred_dir}/admin_email")
elif [ -n "${IMMICH_ADMIN_EMAIL:-}" ]; then
	admin_email="${IMMICH_ADMIN_EMAIL}"
else
	echo "Error: neither admin_email credential nor IMMICH_ADMIN_EMAIL is set." >&2
	exit 1
fi

if [ -z "$admin_email" ] || [ -z "$admin_password" ]; then
	echo "Error: admin email or password is empty." >&2
	exit 1
fi

http_code=$(
	jq -n \
		--arg email "$admin_email" \
		--arg password "$admin_password" \
		--arg name "$IMMICH_ADMIN_NAME" \
		'{email: $email, password: $password, name: $name}' |
		curl -sS -m 10 -o /dev/null -w "%{http_code}" \
			-X POST \
			-H "Content-Type: application/json" \
			--data-binary @- \
			"${IMMICH_LOCAL_URL}/api/auth/admin-sign-up"
)

if [ "$http_code" != "200" ] && [ "$http_code" != "201" ]; then
	echo "Error: Immich admin-sign-up failed with HTTP ${http_code}." >&2
	exit 1
fi

echo "Created initial Immich admin user '${IMMICH_ADMIN_NAME}'."
