#!/usr/bin/env bash
# Exercise the real selector against a stale manifest and an up-to-date archive.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
grep -Fxq 'FROM almalinux:9' "$root/dockerfiles/Dockerfile_almalinux"
# shellcheck disable=SC1090
source <(awk '/^(official_image_for_system|check_image_exists|image_matches_system)\(\) \{/{emit=1} emit; /^}/{emit=0}' "$root/scripts/onedocker.sh")
[[ $(official_image_for_system almalinux) == almalinux:9 ]]
get_arch() { echo amd64; }
_yellow() { :; }
_green() { :; }
docker() {
    case "$1" in
        images) printf '%s\n' ghcr.io/oneclickvirt/docker:almalinux spiritlhl:almalinux-amd64 ;;
        run)
            [[ "$*" == *'--network none'* && "$*" == *'--pull=never'* ]] || exit 1
            local release=10.3
            if [[ "$*" == *'spiritlhl:almalinux-amd64'* ]]; then release=$local_version; fi
            local check=${!#}
            # Execute the OS check with a mock release file, without Docker.
            check=${check/'. /etc/os-release'/"ID=almalinux; VERSION_ID=$release"}
            bash -ec "$check"
            ;;
        *) exit 1 ;;
    esac
}
local_version=9.9
check_image_exists almalinux
# shellcheck disable=SC2154
[[ "$image_name" == spiritlhl:almalinux-amd64 ]]
local_version=10.3
if check_image_exists almalinux; then exit 1; fi
image_matches_system alpine alpine
echo 'AlmaLinux release and cache selection passed'
