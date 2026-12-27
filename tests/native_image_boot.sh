#!/usr/bin/env bash
# Validate the local image, without publishing a port or requiring a password.
set -euo pipefail
image=${1:?expected local image tag}
name="verify-guest-$$"
trap 'docker rm -f "$name" >/dev/null 2>&1 || true' EXIT
docker run --network none -d --name "$name" "$image"
for phase in boot restart; do
    if [[ "$phase" == restart ]]; then docker restart -t 5 "$name"; fi
    deadline=$((SECONDS + 90))
    until docker exec "$name" sh -ec '
        test -s /etc/os-release
        test -s /etc/ssh/ssh_host_ed25519_key
        grep -Eq ":0016 .* 0A " /proc/net/tcp /proc/net/tcp6
    '; do
        if (( SECONDS >= deadline )); then
            echo "Guest SSH unavailable after $phase" >&2
            exit 1
        fi
        sleep 2
    done
done
