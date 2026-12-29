#!/bin/bash
# from
# https://github.com/oneclickvirt/docker
# 2026.02.28

cd /root >/dev/null 2>&1 || exit 1
_red() { echo -e "\033[31m\033[01m$*\033[0m"; }
_green() { echo -e "\033[32m\033[01m$*\033[0m"; }
_yellow() { echo -e "\033[33m\033[01m$*\033[0m"; }
_blue() { echo -e "\033[36m\033[01m$*\033[0m"; }
is_noninteractive() {
    noninteractive="${noninteractive:-${NONINTERACTIVE:-}}"
    export noninteractive
    case "$noninteractive" in
        [Tt][Rr][Uu][Ee]|1|[Yy]|[Yy][Ee][Ss]) return 0 ;;
    esac
    return 1
}
reading() {
    local prompt="$1"
    local var_name="$2"
    local default_value="${3:-}"
    if is_noninteractive; then
        printf -v "$var_name" '%s' "$default_value"
        if [[ "$var_name" == *password* ]]; then
            _yellow "noninteractive=true detected, using the configured or generated password"
        else
            _yellow "noninteractive=true detected, using default for ${var_name}: ${default_value:-<empty>}"
        fi
    elif [[ "$var_name" == *password* ]]; then
        read -rsp "$(_green "$prompt")" "${var_name?}"
        printf '\n'
    else
        read -rp "$(_green "$prompt")" "${var_name?}"
    fi
}
export DEBIAN_FRONTEND=noninteractive
utf8_locale=$(locale -a 2>/dev/null | grep -i -m 1 -E "UTF-8|utf8")
if [[ -z "$utf8_locale" ]]; then
    echo "No UTF-8 locale found"
else
    export LC_ALL="$utf8_locale"
    export LANG="$utf8_locale"
    export LANGUAGE="$utf8_locale"
    echo "Locale set to $utf8_locale"
fi
if [ "$(id -u)" != "0" ]; then
    _red "This script must be run as root" 1>&2
    exit 1
fi
if [ ! -d /usr/local/bin ]; then
    mkdir -p /usr/local/bin
fi
REGEX=("debian" "ubuntu" "centos|red hat|kernel|oracle linux|alma|rocky" "'amazon linux'" "fedora" "arch" "alpine")
PACKAGE_INSTALL=("apt-get -y install" "apt-get -y install" "yum -y install" "yum -y install" "yum -y install" "pacman -Sy --noconfirm --needed" "apk add --no-cache")
CMD=("$(grep -i pretty_name /etc/os-release 2>/dev/null | cut -d \" -f2)" "$(hostnamectl 2>/dev/null | grep -i system | cut -d : -f2)" "$(lsb_release -sd 2>/dev/null)" "$(grep -i description /etc/lsb-release 2>/dev/null | cut -d \" -f2)" "$(grep . /etc/redhat-release 2>/dev/null)" "$(grep . /etc/issue 2>/dev/null | cut -d \\ -f1 | sed '/^[ ]*$/d')" "$(grep -i pretty_name /etc/os-release 2>/dev/null | cut -d \" -f2)")
SYS="${CMD[0]}"
[[ -n $SYS ]] || exit 1
for ((int = 0; int < ${#REGEX[@]}; int++)); do
    if [[ $(echo "$SYS" | tr '[:upper:]' '[:lower:]') =~ ${REGEX[int]} ]]; then
        break
    fi
done
if ! command -v docker >/dev/null 2>&1; then
    _yellow "There is no Docker environment on this machine, please execute the main installation first."
    _yellow "没有Docker环境，请先执行主体安装"
    exit 1
fi
if ! command -v jq >/dev/null 2>&1; then
    ${PACKAGE_INSTALL[int]} jq
fi
image_name="redroid/redroid"
tags=()
while IFS= read -r tag; do
    [[ "$tag" =~ ^[A-Za-z0-9_.-]+$ ]] && tags+=("$tag")
done < <(curl -fsSL --connect-timeout 10 --max-time 30 \
    "https://registry.hub.docker.com/v2/repositories/${image_name}/tags/?page_size=100" | jq -r '.results[].name')
for index in "${!tags[@]}"; do
    echo "$index: ${tags[index]}"
done
while true; do
    _green "Enter the index of the tag you want to print: "
    reading "输入你想要安装的对应序号(留空则默认使用最低版本的镜像)" selected_index "${ANDROID_TAG:-}"
    if [ -z "$selected_index" ]; then
        selected_tag="8.1.0-latest"
        break
    elif is_noninteractive && [[ ! "$selected_index" =~ ^[0-9]+$ ]]; then
        selected_tag="$selected_index"
        break
    else
        if [[ "$selected_index" =~ ^[0-9]{1,3}$ ]] && (( 10#$selected_index < ${#tags[@]} )); then
            selected_tag="${tags[10#$selected_index]}"
            echo "Selected tag: $selected_tag"
            break
        else
            _yellow "Invalid index. Please enter again."
            _yellow "输入的索引无效，请重新输入。"
            if is_noninteractive; then
                _red "Set ANDROID_TAG to an available tag or valid index"
                exit 1
            fi
        fi
    fi
done

name="android"
_green "Please enter the name of the web authentication: (leave it blank for the default name to be onea):"
reading "请输入web验证的名字：(留空则默认名字是onea)：" user_name "${ANDROID_WEB_USER:-onea}"
if [ -z "$user_name" ]; then
    user_name="onea"
fi
_green "Please enter the password for web authentication: (leave it blank to generate a random password):"
reading "请输入web验证的密码：(留空则生成随机密码)：" user_password "${ANDROID_WEB_PASSWORD:-}"
unset ANDROID_WEB_PASSWORD
if [ -z "$user_password" ]; then
    user_password=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')
    if [[ ! "$user_password" =~ ^[0-9a-f]{32}$ ]]; then
        _red "Failed to generate a web authentication password."
        _red "生成网页验证密码失败。"
        exit 1
    fi
fi
# Fetch the matching installer without executing /root/oneandroid.sh left by
# an older release. That script may publish an unauthenticated ADB endpoint.
installer=$(mktemp /tmp/oneclickvirt-android.XXXXXXXX) || exit 1
trap 'rm -f -- "$installer"' EXIT
if ! curl -fsSL --connect-timeout 15 --max-time 120 \
    https://raw.githubusercontent.com/oneclickvirt/docker/main/scripts/oneandroid.sh -o "$installer" ||
   ! grep -qx '# ocv-android-loopback-v1' "$installer" || ! bash -n "$installer"; then
    _red "Cannot verify the loopback installer. 无法确认已下载新版安卓安装脚本。"
    exit 1
fi
ANDROID_WEB_PASSWORD="$user_password" bash "$installer" "$name" "$selected_tag" "$user_name"
