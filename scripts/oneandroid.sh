#!/bin/bash
# from
# https://github.com/oneclickvirt/docker
# ocv-android-loopback-v1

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
        _yellow "noninteractive=true detected, using default for ${var_name}: ${default_value:-<empty>}"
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

check_ipv4() {
    API_NET=("https://ip.sb" "https://ipget.net" "https://ip.ping0.cc" "https://ip4.seeip.org" "https://api.my-ip.io/ip" "https://ipv4.icanhazip.com" "https://api.ipify.org")
    IPV4=""
    for p in "${API_NET[@]}"; do
        response=$(curl -q -fs4m8 "$p" | tr -d '[:space:]')
        if echo "$response" | grep -Eq '^([0-9]{1,3}\.){3}[0-9]{1,3}$'; then
            IPV4="$response"
            break
        fi
    done
    if [ -z "$IPV4" ]; then _red 'Cannot determine public IPv4.'; exit 1; fi
}

is_port_in_use() {
    local port="$1"
    if command -v ss >/dev/null 2>&1 && ss -H -ltn "sport = :${port}" 2>/dev/null | grep -q .; then
        return 0
    fi
    if command -v netstat >/dev/null 2>&1 && netstat -ltn 2>/dev/null | awk '{print $4}' | grep -Eq "[:.]${port}$"; then
        return 0
    fi
    if command -v lsof >/dev/null 2>&1 && lsof -nP -iTCP:"${port}" -sTCP:LISTEN >/dev/null 2>&1; then
        return 0
    fi
    return 1
}

check_nginx() {
    if ! [ -x "$(command -v nginx)" ]; then
        _green "\n Install nginx.\n "
        ${PACKAGE_INSTALL[int]} nginx
    fi
}

check_dig() {
    if ! command -v dig >/dev/null 2>&1; then
        _green "Installing dig (dnsutils/bind-utils)..."
        if command -v apt-get >/dev/null 2>&1; then
            ${PACKAGE_INSTALL[int]} dnsutils
        elif command -v yum >/dev/null 2>&1 || command -v dnf >/dev/null 2>&1; then
            ${PACKAGE_INSTALL[int]} bind-utils
        elif command -v apk >/dev/null 2>&1; then
            ${PACKAGE_INSTALL[int]} bind-tools
        elif command -v pacman >/dev/null 2>&1; then
            ${PACKAGE_INSTALL[int]} bind
        fi
    fi
}

check_openssl() {
    if ! command -v openssl >/dev/null 2>&1; then
        _green "Installing openssl..."
        ${PACKAGE_INSTALL[int]} openssl
    fi
}

die() {
    _red "$*" >&2
    exit 1
}

# The viewer joins the Android network namespace. Only Nginx accepts
# external connections. No Node, ADB daemon or new systemd service on the host.
start_android_pair() {
    guest_id=$(docker create --name "$name" --privileged --restart unless-stopped \
        -p 127.0.0.1:5555:5555 -p 127.0.0.1:8000:8000 \
        -v /root/android/data:/data "$guest_image" \
        androidboot.use_memfd=1 androidboot.redroid_width=720 \
        androidboot.redroid_height=1280 androidboot.redroid_dpi=320) || return 1
    docker start "$guest_id" >/dev/null || return 1
    viewer_id=$(docker create --name "$viewer" --restart unless-stopped \
        --network "container:$guest_id" --label "oneclickvirt.parent-instance=$name" \
        -e ADB_LOCAL_TRANSPORT_MAX_PORT=0 "$viewer_image" sh -c '
            until timeout -k 1 4 adb connect 127.0.0.1:5555 >/dev/null 2>&1 &&
                state=$(timeout -k 1 4 adb -s 127.0.0.1:5555 get-state 2>/dev/null) &&
                [ "$state" = device ] &&
                boot=$(timeout -k 1 4 adb -s 127.0.0.1:5555 shell getprop sys.boot_completed) &&
                [ "$(printf "%s" "$boot" | tr -d "\r")" = 1 ] &&
                timeout -k 1 4 adb -s 127.0.0.1:5555 shell service check display | grep -q "display: found"; do sleep 2; done
            exec npm start') || return 1
    docker start "$viewer_id" >/dev/null || return 1
}

android_boot_timeout() {
    local seconds=180
    case "$1" in
        16.0.0-latest|16.0.0_64only-latest) seconds=1800 ;;
    esac
    printf '%s\n' "${ANDROID_BOOT_TIMEOUT_SECONDS:-$seconds}"
}

# The bundled ws8 server can accept connections after Android restarts
# but fail to enumerate displays. Read its initial packet without input.
android_display_ready() {
    timeout 8 docker exec "$viewer_id" timeout -k 1 6 node -e '
function fail() { process.exit(1) }
const WS = globalThis.WebSocket || require("ws")
const stream = new WS("ws://127.0.0.1:8886/")
stream.binaryType = "arraybuffer"
let received = false
function unavailable() { fail("scrcpy display unavailable") }
const timer = setTimeout(unavailable, 3500)
stream.onerror = unavailable
stream.onclose = () => { if (!received) unavailable() }
stream.onmessage = event => {
  if (received) return
  if (!(event.data instanceof ArrayBuffer)) unavailable()
  const b = Buffer.from(event.data)
  if (b.length < 94 || b.toString("ascii", 0, 14) !== "scrcpy_initial" ||
      b.readInt32BE(78) < 1 || b.readInt32BE(82) !== 0 ||
      b.readInt32BE(86) <= 0 || b.readInt32BE(90) <= 0) unavailable()
  received = true
  clearTimeout(timer)
  stream.close()
}'
}

wait_android() {
    local deadline=$((SECONDS + boot_seconds)) state boot code consecutive=0
    while (( SECONDS < deadline )); do
        state=$(timeout 5 docker inspect -f '{{.State.Status}}' "$guest_id") || return 1
        case "$state" in exited|dead) return 1 ;; esac
        if boot=$(timeout 8 docker exec "$viewer_id" timeout -k 1 4 adb -s 127.0.0.1:5555 shell getprop sys.boot_completed 2>/dev/null) &&
           [ "${boot%$'\r'}" = 1 ] &&
           code=$(curl -q --noproxy '*' -s --max-time 4 -o /dev/null -w '%{http_code}' http://127.0.0.1:8000/) &&
           [ "$code" = 200 ] && android_display_ready; then
            consecutive=$((consecutive + 1))
            if [ "$consecutive" -eq 2 ]; then return 0; fi
        else
            consecutive=0
        fi
        sleep 3
    done
    return 1
}

# Only touch files created by this installer. Reuse an existing password
# file on rollback if a later nginx test fails.
cleanup_android_partial() {
    if [ "$installed" != true ]; then
        if [ "$proxy_changed" = true ]; then
            if [ -e "$work/proxy.old" ]; then
                mv -f "$work/proxy.old" "$proxy"
                mv -f "$work/auth.old" "$auth"
            else
                rm -f -- "$proxy" "$auth"
            fi
            nginx -t >/dev/null 2>&1 && nginx -s reload >/dev/null 2>&1 || true
        fi
        [ -z "$viewer_id" ] || docker rm -fv "$viewer_id" >/dev/null 2>&1 || true
        [ -z "$guest_id" ] || docker rm -fv "$guest_id" >/dev/null 2>&1 || true
    fi
    rm -rf -- "$work"
}

prepare_proxy() {
    local choice hashed_password worker_group
    reading "Bind a domain? / 是否绑定域名？(yes/no) " choice "${ANDROID_BIND_DOMAIN:-no}"
    case "$choice" in
        [Yy][Ee][Ss])
            reading "Domain / 域名 " domain_name "${ANDROID_DOMAIN:-}"
            [[ "$domain_name" =~ ^[A-Za-z0-9][A-Za-z0-9.-]*$ ]] || return 1
            check_dig
            dig +short A "$domain_name" | grep -Fxq "$IPV4" || return 1 ;;
        *) domain_name="$IPV4" ;;
    esac
    hashed_password=$(printf '%s\n' "$user_password" | openssl passwd -apr1 -stdin) || return 1
    [ -n "$hashed_password" ] || return 1
    printf '%s:%s\n' "$user_name" "$hashed_password" > "$work/auth" || return 1
    # Nginx needs read access as its worker user.
    worker_group=$(awk '$1=="user" {gsub(/;/,""); print ($3 ? $3 : $2);exit}' /etc/nginx/nginx.conf)
    [ -n "$worker_group" ] || worker_group=$(nginx -V 2>&1 | sed -n 's/.*--group=\([^ ]*\).*/\1/p')
    [ -n "$worker_group" ] && chgrp "$worker_group" "$work/auth" && chmod 0640 "$work/auth" || return 1
    cat > "$work/proxy" <<CONF
# Managed by oneclickvirt/docker oneandroid.sh
server {
    listen 80;
    server_name $domain_name;
    auth_basic "Android";
    auth_basic_user_file $auth;
    location / {
        proxy_pass http://127.0.0.1:8000;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_read_timeout 3600s;
    }
}
CONF
}

install_proxy() {
    if [ -f "$proxy" ]; then
        cp -p "$proxy" "$work/proxy.old" && cp -p "$auth" "$work/auth.old" || return 1
    fi
    proxy_changed=true
    mv -f "$work/auth" "$auth" && mv -f "$work/proxy" "$proxy" && nginx -t || return 1
    if ! nginx -s reload 2>/dev/null; then
        if command -v systemctl >/dev/null && [ -d /run/systemd/system ] && systemctl cat nginx.service >/dev/null 2>&1; then
            systemctl start nginx || return 1
        else
            nginx || return 1
        fi
    fi
    local code token
    token=$(printf '%s:%s' "$user_name" "$user_password" | openssl base64 -A) || return 1
    for _ in {1..10}; do
        code=$(curl -q --noproxy '*' -s --max-time 3 -o /dev/null -w '%{http_code}' \
            -H "Host: $domain_name" http://127.0.0.1/)
        if [ "$code" = 401 ]; then
            code=$(printf 'header = "Authorization: Basic %s"\n' "$token" | \
                curl -q --config - --noproxy '*' -s --max-time 3 -o /dev/null -w '%{http_code}' \
                -H "Host: $domain_name" http://127.0.0.1/)
            [ "$code" = 200 ] && return 0
        fi
        sleep 1
    done
    return 1
}

name="${1:-android}"
selected_tag="${2:-8.1.0-latest}"
user_name="${3:-onea}"
user_password="${4:-${ANDROID_WEB_PASSWORD:-}}"
unset ANDROID_WEB_PASSWORD
viewer="ocv-scrcpy-$name"
guest_image="redroid/redroid:$selected_tag"
viewer_image="shmayro/scrcpy-web@sha256:952c4b5493c677c68fa573f0ffd96e87d15fbb65169a90d9715c00ea3e84a92c"
boot_seconds=$(android_boot_timeout "$selected_tag")
[[ "$name" =~ ^[a-zA-Z0-9][a-zA-Z0-9_.-]*$ && "$selected_tag" =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.-]*$ ]] || die "Invalid Android name or tag"
[[ "$user_name" =~ ^[A-Za-z0-9_.@-]+$ ]] || die "Invalid web username"
[[ "$boot_seconds" =~ ^[1-9][0-9]{0,5}$ && "$boot_seconds" -le 172800 ]] || die "Invalid ANDROID_BOOT_TIMEOUT_SECONDS"
if [ -z "$user_password" ]; then
    check_openssl
    user_password=$(openssl rand -hex 16) || die "Password generation failed"
fi
[[ "$user_password" != *$'\r'* && "$user_password" != *$'\n'* ]] || die "Invalid password"
for cmd in docker curl timeout; do command -v "$cmd" >/dev/null || die "Missing $cmd"; done
endpoint="${DOCKER_HOST:-}"
if [ -n "${DOCKER_CONTEXT:-}" ] || [ -z "$endpoint" ]; then
    endpoint=$(docker context inspect -f '{{.Endpoints.docker.Host}}') || die "Cannot inspect Docker context"
fi
[[ "$endpoint" == unix://* ]] || die "Run the installer on the Docker host with a local Docker context"
docker info >/dev/null || die "Docker is unavailable"
for container in "$name" "$viewer"; do
    if docker container inspect "$container" >/dev/null 2>&1; then
        die "Existing container / 容器已存在 $container"
    fi
done
for port in 5555 8000; do
    if is_port_in_use "$port"; then die "Port already in use / 端口已被占用 $port"; fi
done
if command -v systemctl >/dev/null && systemctl is-enabled --quiet ws-scrcpy.service 2>/dev/null; then
    die "Check the existing ws-scrcpy.service before migration. 请先核对旧版服务。"
fi
proxy=/etc/nginx/conf.d/oneclickvirt-android.conf
auth=/etc/nginx/oneclickvirt-android.htpasswd
if [ -L "$proxy" ] || [ -L "$auth" ] || [ -e "$proxy" ] || [ -e "$auth" ]; then
    [ ! -L "$proxy" ] && [ ! -L "$auth" ] && [ -f "$auth" ] && [ -f "$proxy" ] &&
        grep -Fxq '# Managed by oneclickvirt/docker oneandroid.sh' "$proxy" || die "Existing Nginx files are not managed by this installer"
fi
[ ! -e /etc/nginx/sites-enabled/reverse-proxy ] || die "Check the existing Nginx reverse-proxy before migration"
check_ipv4
check_openssl
check_nginx
command -v nginx >/dev/null && [ -d /etc/nginx/conf.d ] || die "Nginx conf.d not found"
if ! grep -qw binder /proc/filesystems; then
    if ! modprobe binder_linux devices=binder,hwbinder,vndbinder && command -v apt-get >/dev/null; then
        apt-get -y install "linux-modules-extra-$(uname -r)" && modprobe binder_linux devices=binder,hwbinder,vndbinder
    fi
fi
grep -qw binder /proc/filesystems || die "Android binderfs is unavailable / 宿主机缺少 binderfs"
work=$(mktemp -d /etc/nginx/.ocv-android.XXXXXXXX) || exit 1
installed=false
proxy_changed=false
guest_id=
viewer_id=
trap cleanup_android_partial EXIT
trap 'exit 1' HUP INT TERM
prepare_proxy || die "Cannot prepare Nginx. Check the domain and credentials."
docker pull "$viewer_image" && docker pull "$guest_image" || die "Android image download failed"
case "${ANDROID_RESET_DATA:-}" in
    [Tt][Rr][Uu][Ee]|1|[Yy]|[Yy][Ee][Ss])
        if [ -d /root/android/data ]; then
            saved="/root/android/data.before-$(date -u +%Y%m%dT%H%M%SZ)-$$"
            mv /root/android/data "$saved" || die "Cannot preserve existing Android data"
            _yellow "Saved previous data / 已保留原数据 $saved"
        fi ;;
esac
mkdir -p /root/android/data || exit 1
start_android_pair || die "Android or viewer creation failed / 安卓或查看器创建失败"
wait_android || die "Android or viewer was not ready within ${boot_seconds}s. 安卓或查看器未就绪，已保留数据目录。"
install_proxy || die "Nginx configuration failed / Nginx 配置失败"
(umask 077; printf '%s\n' "$name $selected_tag $user_name $user_password http://${domain_name:-$IPV4}:80" > "$work/info") &&
    mv -f "$work/info" /root/android_info || die "Cannot save Android access details"
installed=true
_green "Android and viewer ready / 安卓和查看器已就绪"
_blue "Web: http://${domain_name:-$IPV4}/"
_blue "Login / 登录凭据: /root/android_info"
