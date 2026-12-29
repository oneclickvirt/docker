#!/usr/bin/env bash
# Run the installer's shell functions against deterministic local substitutes.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
script="$root/scripts/oneandroid.sh"
fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT
for fn in start_android_pair wait_android cleanup_android_partial; do
    source <(awk -v key="$fn() {" '$0==key{on=1} on{print} on && /^}/{exit}' "$script")
done

name=android viewer=ocv-scrcpy-android
guest_image=redroid/redroid:8.1.0-latest viewer_image=viewer
guest_id="" viewer_id=""
docker() {
    printf '%s\n' "$*" >> "$fixture/docker"
    case "$1:$2" in
        create:--name) printf '%s-id\n' "$3" ;;
        start:*|rm:*) return 0 ;;
        *) return 1 ;;
    esac
}
start_android_pair
grep -Fq -- '-p 127.0.0.1:5555:5555 -p 127.0.0.1:8000:8000' "$fixture/docker"
grep -Fq -- '--network container:android-id' "$fixture/docker"
grep -Fq 'timeout -k 1 4 adb connect 127.0.0.1:5555' "$fixture/docker"

boot_seconds=60
timeout() {
    if [ "$3" = inspect ]; then echo "${fixture_state:-running}"; return; fi
    [[ "$*" == *"exec ocv-scrcpy-android-id timeout -k 1 4 adb"* ]] || return 1
    echo probe >> "$fixture/probes"
    if [ "$(wc -l < "$fixture/probes")" -eq 1 ]; then echo 0; else printf '1\r\n'; fi
}
curl() {
    echo http >> "$fixture/http"
    if [ "$(wc -l < "$fixture/http")" -eq 2 ]; then echo 502; else echo 200; fi
}
sleep() { :; }
wait_android
[ "$(wc -l < "$fixture/probes")" -eq 5 ]
[ "$(wc -l < "$fixture/http")" -eq 4 ]
fixture_state=exited
if wait_android; then exit 1; fi
installed=false proxy_changed=false work="$fixture/work"
mkdir "$work"
cleanup_android_partial
tail -2 "$fixture/docker" | diff -u <(printf '%s\n' 'rm -fv ocv-scrcpy-android-id' 'rm -fv android-id') -
if grep -Eq 'pkill|killall|docker rmi|rm -rf /root/android/data|^ *-p 5555:' "$script"; then exit 1; fi
echo 'Android loopback ports, startup checks and scoped cleanup passed'
