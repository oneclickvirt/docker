#!/usr/bin/env bash
# No published ports, credentials, or contact with the registry.
set -euo pipefail
image=${1:?expected local image tag}
if [[ "$image" == spiritlhl:almalinux-* ]]; then
    # shellcheck disable=SC2016
    docker run --pull=never --network none --rm --entrypoint /bin/sh "$image" -ec '
        . /etc/os-release
        [ "$ID" = almalinux ] && [ "${VERSION_ID%%.*}" = 9 ]'
fi
name="verify-guest-$$-$RANDOM"
trap 'docker rm -f "$name-a" "$name-b" >/dev/null 2>&1 || true' EXIT

docker run --pull=never --network none --rm --entrypoint /bin/sh "$image" -ec '
    for file in /etc/ssh/ssh_host_*; do
        if [ -e "$file" ]; then echo "Image contains a host key" >&2; exit 1; fi
    done'
fingerprint() {
    local deadline=$((SECONDS + 90))
    until docker exec "$1" sh -ec '
        test -s /etc/os-release
        test -s /etc/ssh/ssh_host_ed25519_key
        grep -Eq ":0016 .* 0A " /proc/net/tcp /proc/net/tcp6
        sha256sum /etc/ssh/ssh_host_ed25519_key.pub
    '; do
        if (( SECONDS >= deadline )); then
            echo "Guest SSH unavailable on $1" >&2
            return 1
        fi
        sleep 2
    done
}
docker run --pull=never --network none -d --name "$name-a" "$image"
first=$(fingerprint "$name-a")
docker restart -t 5 "$name-a"
restarted=$(fingerprint "$name-a")
[[ -n $first && $first == "$restarted" ]] || { echo 'Host key changed after restart' >&2; exit 1; }
docker run --pull=never --network none -d --name "$name-b" "$image"
second=$(fingerprint "$name-b")
[[ -n $second && $first != "$second" ]] || { echo 'Guests share a host key' >&2; exit 1; }
echo 'Guest boot, SSH, restart and host key isolation passed'
