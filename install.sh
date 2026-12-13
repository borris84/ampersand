#!/bin/bash
# install.sh: installs Ampersand (https://borris84.github.io/ampersand/)
#
#   curl -fsSL https://borris84.github.io/ampersand/install.sh | sudo bash
#
# Looks at this system (the Linux distribution and the architecture), says which of
# the programs can be installed on it, and installs the ones that are chosen:
#
#   amp-hub      a conference hub (Debian 13, amd64 or arm64)
#   asl-parrot   an echo test node (Debian 13, amd64 or arm64)
#   amp-server   a node with a radio (Debian 13, amd64 or arm64)
#   amp-central  a web page for all of your hubs (Debian 12/13, Ubuntu 22.04 or later)
#
# The programs come from their GitHub releases (built for Debian 13). Running it again
# upgrades what is installed and keeps the settings. See --help for running it without
# questions (ex: from a script).
#
# Copyright (C) 2026 N2DYI. GNU General Public License, version 3 or later.

set -uo pipefail

INSTALLER_URL=https://borris84.github.io/ampersand/install.sh
OWNER=borris84
LIB_DIR=/usr/lib/ampersand
SHARE_DIR=/usr/share/ampersand
VERSIONS_DIR=$SHARE_DIR/installed
DOWNLOAD_DIR=/var/cache/ampersand
LDCONF=/etc/ld.so.conf.d/ampersand.conf
PROGRAMS=(amp-hub asl-parrot amp-server amp-central)

# Options (see usage)
UNATTENDED=0
WANT=()
UPGRADE_ONLY=0
CHECK_ONLY=0
FORCE=0
UNINSTALL=""
PURGE=0
PIN_VERSION=""
FROM_DIR=""
NO_START=0
OPT_NODE=""
OPT_PASSWORD=""
OPT_IAX_PORT=""
OPT_HTTP_PORT=""
OPT_HTTP_PASSWORD=""
OPT_DOMAIN=""
OPT_ADMIN=""
OPT_ADMIN_PASSWORD=""

usage() {
    cat <<'EOF'
Ampersand installer

  install.sh                      Asks what to install (or upgrade)
  install.sh --check              Says which installed programs have a newer release
                                  (changes nothing; exit status 0: all up to date,
                                  10: upgrades are out, 1: couldn't tell)
  install.sh --upgrade            Upgrades what is installed and has a newer release,
                                  keeping the settings (--force: reinstall them all)
  install.sh --install NAMES      Installs these without asking (comma separated):
                                  amp-hub, asl-parrot, amp-server, amp-central
  install.sh --uninstall NAME     Removes a program (its settings stay, unless --purge)

Settings for --install (otherwise the defaults are used):
  --node N --password P           amp-hub, asl-parrot: the node number and its
                                  AllStarLink password
  --iax-port N                    amp-hub, asl-parrot: the UDP port (default 4569)
  --http-port N                   amp-server: the web page's port (default 8080)
  --http-password P               amp-server: a password for the web page
  --domain NAME                   amp-central: a name for HTTPS with Caddy
  --admin NAME                    amp-central: the first user (an admin)
  --admin-password P              ... and its password

Other options:
  --version TAG                   A release other than the latest (ex: v2026.12.04)
  --from DIR                      Use the release files in DIR (no download)
  --no-start                      Install, but don't start anything
  -h, --help                      This
EOF
}

die() {
    printf '\nError: %s\n' "$*" >&2
    exit 1
}

trap 'echo; echo "Installation stopped."; exit 130' INT

say() { printf '%s\n' "$*"; }

step() {
    STEP_NO=$((STEP_NO + 1))
    echo
    echo "Step $STEP_NO: $1"
}
STEP_NO=0

# ask_yn QUESTION [y|n]: 0 for yes. Unattended: the default.
ask_yn() {
    local question=$1 default=${2:-} hint answer
    if (( UNATTENDED )); then
        [[ $default == y ]]
        return
    fi
    case $default in
        y) hint="[Y/n]" ;;
        n) hint="[y/N]" ;;
        *) hint="[y/n]" ;;
    esac
    while true; do
        read -r -p "$question $hint " answer || die "No answer given."
        answer=${answer,,}
        [[ -z $answer ]] && answer=$default
        case $answer in
            y|yes) return 0 ;;
            n|no) return 1 ;;
        esac
        say "Please answer y or n."
    done
}

# ask VAR QUESTION DEFAULT [CHECK]: reads an answer into VAR (the default on Enter).
# CHECK is a function that returns 0 for a good answer.
ask() {
    local __var=$1 question=$2 default=$3 check=${4:-} answer
    if (( UNATTENDED )); then
        printf -v "$__var" '%s' "$default"
        return
    fi
    while true; do
        if [[ -n $default ]]; then
            read -r -p "$question [$default]: " answer || die "No answer given."
        else
            read -r -p "$question: " answer || die "No answer given."
        fi
        [[ -z $answer ]] && answer=$default
        if [[ -z $check ]] || $check "$answer"; then
            printf -v "$__var" '%s' "$answer"
            return
        fi
    done
}

# ask_secret VAR QUESTION: a password (not shown); may be empty.
ask_secret() {
    local __var=$1 question=$2 answer
    if (( UNATTENDED )); then
        printf -v "$__var" '%s' ""
        return
    fi
    read -r -s -p "$question (it is not shown): " answer || die "No answer given."
    echo
    printf -v "$__var" '%s' "$answer"
}

is_node_number() {
    [[ $1 =~ ^[0-9]{4,7}$ ]] && return 0
    say "A node number is 4 to 7 digits."
    return 1
}
is_port() {
    [[ $1 =~ ^[0-9]+$ ]] && (( $1 >= 1 && $1 <= 65535 )) && return 0
    say "A port is a number from 1 to 65535."
    return 1
}
is_name() {
    [[ $1 =~ ^[A-Za-z0-9._-]+$ ]] && return 0
    say "Letters, digits, dots, dashes and underscores only."
    return 1
}
is_domain_or_empty() {
    [[ -z $1 || $1 =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?\.[A-Za-z]{2,}$ ]] && return 0
    say "A domain name like central.example.com (or nothing, to skip)."
    return 1
}

# ----- This system ------------------------------------------------------------------

OS_ID="" OS_VER="" OS_NAME="" OS_LIKE=""
detect_system() {
    [[ -r /etc/os-release ]] || die "Can't tell which Linux this is (no /etc/os-release)."
    # shellcheck disable=SC1091
    OS_ID=$(. /etc/os-release; echo "${ID:-}")
    OS_VER=$(. /etc/os-release; echo "${VERSION_ID:-}")
    OS_NAME=$(. /etc/os-release; echo "${PRETTY_NAME:-$ID $VERSION_ID}")
    OS_LIKE=$(. /etc/os-release; echo "${ID_LIKE:-}")
    if command -v dpkg > /dev/null; then
        ARCH=$(dpkg --print-architecture)
    else
        case $(uname -m) in
            x86_64) ARCH=amd64 ;;
            aarch64|arm64) ARCH=arm64 ;;
            armv7l|armv6l) ARCH=armhf ;;
            *) ARCH=$(uname -m) ;;
        esac
    fi
    HAVE_SYSTEMD=0
    [[ -d /run/systemd/system ]] && HAVE_SYSTEMD=1
}

# Debian 13 on amd64 or arm64 (Raspberry Pi OS 64-bit says it is Debian too)
debian13_ok() {
    [[ $OS_ID == debian && $OS_VER == 13 && ( $ARCH == amd64 || $ARCH == arm64 ) ]]
}

# Debian 12 or 13, or Ubuntu 22.04 or later, any architecture
central_ok() {
    case $OS_ID in
        debian) [[ $OS_VER == 12 || $OS_VER == 13 ]] ;;
        ubuntu) [[ ${OS_VER%%.*} =~ ^[0-9]+$ ]] && (( ${OS_VER%%.*} >= 22 )) ;;
        *) return 1 ;;
    esac
}

compatible() {
    case $1 in
        amp-central) central_ok ;;
        *) debian13_ok ;;
    esac
}

needs() {
    case $1 in
        amp-central) echo "Debian 12 or 13, or Ubuntu 22.04 or later" ;;
        *) echo "Debian 13 on amd64 or arm64" ;;
    esac
}

describe() {
    case $1 in
        amp-hub) echo "A conference hub: AllStarLink nodes, apps and EchoLink stations talking together, with no radio. Several nodes on one port, channels, links, allmon3, streaming." ;;
        asl-parrot) echo "An echo test node: callers talk and hear themselves played back, with a report on their audio (levels, noise, the CODEC)." ;;
        amp-server) echo "An AllStarLink node with a radio, on a computer with a USB radio interface (CM108, SHARI, SA818). Set up from its web page." ;;
        amp-central) echo "A web page to watch and run all of your hubs from one place (they need amp-hub). Works well with screen readers." ;;
    esac
}

installed_version() {
    [[ -f $VERSIONS_DIR/$1 ]] && cat "$VERSIONS_DIR/$1"
}

# needs_upgrade INSTALLED TAG: 0 when TAG should replace INSTALLED (newer; with
# --version, any other one)
needs_upgrade() {
    local have=$1 tag=$2
    [[ -n $tag && $tag != "$have" ]] || return 1
    [[ -n $PIN_VERSION ]] && return 0
    [[ $(printf '%s\n%s\n' "$have" "$tag" | sort -V | tail -1) == "$tag" ]]
}

# --check: each installed program, its release and the latest one
check_upgrades() {
    local n have tag any=0 out=0 unknown=0
    for n in "${PROGRAMS[@]}"; do
        have=$(installed_version "$n")
        [[ -n $have ]] || continue
        any=1
        remember_tags "$n"
        tag=${TAG_CACHE[$n]}
        if [[ -z $tag ]]; then
            say "$n $have: couldn't find its latest release (https://github.com/$OWNER/$n/releases)."
            unknown=1
        elif needs_upgrade "$have" "$tag"; then
            if [[ -n $PIN_VERSION ]]; then
                say "$n $have: --version would change it to $tag."
            else
                say "$n $have: $tag is out."
            fi
            out=1
        else
            say "$n $have: up to date."
        fi
    done
    if (( ! any )); then
        say "Nothing is installed."
        return 0
    fi
    if (( out )); then
        say "To upgrade: curl -fsSL $INSTALLER_URL | sudo bash -s -- --upgrade${PIN_VERSION:+ --version $PIN_VERSION}"
        return 10
    fi
    (( unknown )) && return 1
    return 0
}

# ----- Releases ---------------------------------------------------------------------

APT_UPDATED=0
apt_install() {
    local missing=()
    for p in "$@"; do
        dpkg-query -W -f='${Status}' "$p" 2> /dev/null | grep -q 'install ok installed' || missing+=("$p")
    done
    (( ${#missing[@]} )) || return 0
    if (( ! APT_UPDATED )); then
        say "Updating the package lists..."
        apt-get update -qq || die "apt-get update failed."
        APT_UPDATED=1
    fi
    say "Installing: ${missing[*]}"
    DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "${missing[@]}" > /dev/null \
        || die "Couldn't install ${missing[*]}."
}

# The latest tags, looked up once (remember_tags) so that release_tag, which runs in
# a subshell, doesn't ask GitHub again
declare -A TAG_CACHE=()
remember_tags() {
    local n
    for n in "$@"; do
        [[ -n ${TAG_CACHE[$n]+x} ]] || TAG_CACHE[$n]=$(release_tag "$n")
    done
}

# The tag of the release to install: --version, or the latest
release_tag() {
    local repo=$1 tag
    if [[ -n ${TAG_CACHE[$repo]+x} ]]; then
        echo "${TAG_CACHE[$repo]}"
        return
    fi
    if [[ -n $PIN_VERSION ]]; then
        echo "$PIN_VERSION"
        return
    fi
    if [[ -n $FROM_DIR ]]; then
        # (the newest one there)
        tag=$(ls "$FROM_DIR" 2> /dev/null | sed -n "s/^$repo-\(.*\)-$ARCH\.tar\.gz$/v\1/p" | sort -V | tail -1)
        [[ -n $tag ]] || tag=$(ls "$FROM_DIR" 2> /dev/null | sed -n "s/^$repo-\(.*\)\.tar\.gz$/v\1/p" | sort -V | tail -1)
        echo "$tag"
        return
    fi
    tag=$(curl -fsSL "https://api.github.com/repos/$OWNER/$repo/releases/latest" 2> /dev/null \
        | grep -m1 '"tag_name"' | sed 's/.*"tag_name": *"\([^"]*\)".*/\1/')
    echo "$tag"
}

# fetch FILE URL: from --from, or downloaded (into DOWNLOAD_DIR)
fetch() {
    local file=$1 url=$2
    mkdir -p "$DOWNLOAD_DIR"
    if [[ -n $FROM_DIR ]]; then
        [[ -f $FROM_DIR/$file ]] || die "$file isn't in $FROM_DIR."
        cp "$FROM_DIR/$file" "$DOWNLOAD_DIR/$file"
        return
    fi
    say "Downloading $url"
    curl -fSL --retry 3 -o "$DOWNLOAD_DIR/$file.part" "$url" || die "Couldn't download $url"
    mv "$DOWNLOAD_DIR/$file.part" "$DOWNLOAD_DIR/$file"
    # Checked against the release's SHA256SUMS, when it has one
    local sums
    sums=$(curl -fsSL "${url%/*}/SHA256SUMS" 2> /dev/null) || sums=""
    if [[ -n $sums ]]; then
        local want got
        want=$(awk -v f="$file" '$2 == f {print $1}' <<< "$sums")
        got=$(sha256sum "$DOWNLOAD_DIR/$file" | awk '{print $1}')
        [[ -z $want || $want == "$got" ]] || die "$file doesn't match the release's SHA256SUMS."
        [[ -n $want ]] && say "Checked against SHA256SUMS."
    fi
}

# ----- Services ----------------------------------------------------------------------

service_running() {
    (( HAVE_SYSTEMD )) && systemctl is-active --quiet "$1"
}

stop_service() {
    if service_running "$1"; then
        say "Stopping $1..."
        systemctl stop "$1"
    fi
}

start_service() {
    local name=$1
    if (( ! HAVE_SYSTEMD )); then
        say "systemd isn't running here: start $name yourself."
        return
    fi
    systemctl daemon-reload
    systemctl enable "$name" > /dev/null 2>&1
    if (( NO_START )); then
        say "$name is set to start at boot (not started now: --no-start)."
        return
    fi
    systemctl restart "$name"
    sleep 2
    if systemctl is-active --quiet "$name"; then
        say "$name is running. Its log: journalctl -u $name -f"
    else
        say "$name didn't start. What it said:"
        journalctl -u "$name" -n 20 --no-pager 2> /dev/null | sed 's/^/  /'
    fi
}

add_user() {
    local user=$1 home=$2
    id "$user" > /dev/null 2>&1 && return
    useradd --system --user-group --home-dir "$home" --no-create-home --shell /usr/sbin/nologin "$user" \
        || die "Couldn't add the user $user."
}

# set_env FILE NAME VALUE: sets NAME=VALUE in an env file (quoted when it has spaces)
set_env() {
    local file=$1 name=$2 value=$3 line
    if [[ $value =~ [[:space:]\$\"] ]]; then
        line="$name=\"${value//\"/\\\"}\""
    else
        line="$name=$value"
    fi
    if grep -q "^$name=" "$file"; then
        local tmp
        tmp=$(mktemp)
        awk -v n="$name" -v l="$line" 'index($0, n "=") == 1 && !done { print l; done = 1; next } { print }' \
            "$file" > "$tmp" && cat "$tmp" > "$file"
        rm -f "$tmp"
    else
        printf '%s\n' "$line" >> "$file"
    fi
}

get_env() {
    [[ -f $1 ]] && sed -n "s/^$2=\"\{0,1\}\([^\"]*\)\"\{0,1\}$/\1/p" "$1" | head -1
}

# A port another Ampersand program here uses already (the IAX ports)
port_in_use_by() {
    local port=$1 me=$2 f n
    for n in amp-hub asl-parrot; do
        [[ $n == "$me" ]] && continue
        f=/etc/$n.env
        [[ $(get_env "$f" AMP_IAX_PORT) == "$port" ]] && { echo "$n"; return; }
    done
    if [[ $me != amp-server && -f /var/lib/amp-server/amp-server.json ]] &&
        grep -q "\"iaxPort\": *\"\{0,1\}$port\"\{0,1\}[,}]" /var/lib/amp-server/amp-server.json; then
        echo amp-server
    fi
}

free_iax_port() {
    local p=4569
    while [[ -n $(port_in_use_by "$p" "$1") ]]; do p=$((p + 1)); done
    echo "$p"
}

spaced() { echo "$1" | sed 's/./& /g; s/ $//'; }

# ----- The C++ programs (Debian 13) --------------------------------------------------

runtime_packages() {
    local p=(ca-certificates curl libcurl3t64-gnutls libopus0 libgsm1 libmp3lame0 libshout3)
    case $1 in
        amp-server) p+=(libasound2t64 libusb-1.0-0 alsa-utils) ;;
    esac
    echo "${p[@]}"
}

# install_release NAME: downloads and puts in place the files of a release
install_release() {
    local name=$1 tag file dir
    tag=$(release_tag "$name")
    [[ -n $tag ]] || die "No release of $name found (https://github.com/$OWNER/$name/releases)."
    local ver=${tag#v}
    file=$name-$ver-$ARCH.tar.gz
    fetch "$file" "https://github.com/$OWNER/$name/releases/download/$tag/$file"
    dir=$(mktemp -d)
    tar -xzf "$DOWNLOAD_DIR/$file" -C "$dir" || die "$file isn't a good tarball."
    local src=$dir/$name-$ver-$ARCH
    [[ -d $src/bin ]] || die "$file doesn't hold $name-$ver-$ARCH/bin."

    stop_service "$name"
    install -m 755 "$src"/bin/* /usr/bin/
    if [[ -d $src/lib ]] && compgen -G "$src/lib/*" > /dev/null; then
        mkdir -p "$LIB_DIR"
        cp -a "$src"/lib/. "$LIB_DIR/"
        echo "$LIB_DIR" > "$LDCONF"
        ldconfig
    fi
    if [[ -d $src/share/piper ]]; then
        mkdir -p "$SHARE_DIR/piper"
        cp -a "$src"/share/piper/. "$SHARE_DIR/piper/"
    fi
    mkdir -p "$SHARE_DIR/$name"
    cp -a "$src"/etc/. "$SHARE_DIR/$name/"
    INSTALLED_TAG=$tag
    rm -rf -- "${dir:?}"
}

record_version() {
    mkdir -p "$VERSIONS_DIR"
    echo "$2" > "$VERSIONS_DIR/$1"
}

# A hub or a parrot: the same steps, their own settings
install_node_program() {
    local name=$1 fresh=0 env=/etc/$1.env
    step "$name: the programs it needs"
    apt_install $(runtime_packages "$name")
    step "$name: the release"
    install_release "$name"
    add_user "$name" "/var/lib/$name"
    cp "$SHARE_DIR/$name/$name.service" "/etc/systemd/system/$name.service"

    step "$name: settings ($env)"
    if [[ ! -f $env ]]; then
        fresh=1
        cp "$SHARE_DIR/$name/$name.env" "$env"
        local node password port default_port
        default_port=$(free_iax_port "$name")
        if [[ -n $OPT_NODE ]]; then node=$OPT_NODE; else
            ask node "The node number (from AllStarLink)" "" is_node_number; fi
        if [[ -n $OPT_PASSWORD ]]; then password=$OPT_PASSWORD; else
            ask_secret password "The node's AllStarLink password (Enter to set it later)"; fi
        if [[ -n $OPT_IAX_PORT ]]; then port=$OPT_IAX_PORT; else
            ask port "The UDP port for calls (IAX)" "$default_port" is_port; fi
        local other
        other=$(port_in_use_by "$port" "$name")
        [[ -n $other ]] && say "Note: $other uses port $port too: they can't both run like that."
        set_env "$env" AMP_NODE0_NUMBER "${node:-999999}"
        [[ -n $password ]] && set_env "$env" AMP_NODE0_PASSWORD "$password"
        set_env "$env" AMP_IAX_PORT "$port"
        # A hub greets app callers only (nodes that link in would transmit it)
        if [[ $name == amp-hub ]]; then
            local welcome
            welcome="Welcome to node $(spaced "${node:-999999}")."
            set_env "$env" AMP_APP_GREETING_TEXT "$welcome There are \$links stations connected."
            set_env "$env" AMP_APP_GREETING_TEXT_ALONE "$welcome You are the only one connected."
            # (an older release's template says it to every caller: off)
            sed -i 's/^AMP_NODE0_GREETING=/#AMP_NODE0_GREETING=/' "$env"
        fi
        say "Saved. Everything else is in $env (see its comments)."
    else
        say "Kept as it is."
    fi
    # Piper is installed here
    set_env "$env" AMP_PIPER_DIR "$SHARE_DIR/piper"
    chown root:"$name" "$env"
    chmod 640 "$env"

    step "$name: starting it"
    start_service "$name"
    record_version "$name" "$INSTALLED_TAG"

    local port
    port=$(get_env "$env" AMP_IAX_PORT)
    SUMMARY+=("$name $INSTALLED_TAG: settings in $env. Open UDP port ${port:-4569} to the internet (forward it on your router). Commands: $name-rx help")
    (( fresh )) && [[ $name == amp-hub ]] && SUMMARY+=("amp-hub: the hub's guide: https://github.com/$OWNER/amp-hub/blob/codec-48k/docs/user.md")
}

install_amp_server() {
    local env=/etc/amp-server.env fresh=0
    step "amp-server: the programs it needs"
    apt_install $(runtime_packages amp-server)
    step "amp-server: the release"
    install_release amp-server
    add_user amp-server /var/lib/amp-server
    usermod -a -G audio,plugdev,dialout amp-server 2> /dev/null
    cp "$SHARE_DIR/amp-server/amp-server.service" /etc/systemd/system/amp-server.service

    step "amp-server: the radio interface (CM108 udev rules)"
    cp "$SHARE_DIR/amp-server/99-cm108-ampersand.rules" /etc/udev/rules.d/
    cp "$SHARE_DIR/amp-server/50-cm108-ampersand.hwdb" /etc/udev/hwdb.d/
    if command -v udevadm > /dev/null && (( HAVE_SYSTEMD )); then
        systemd-hwdb update 2> /dev/null
        udevadm control --reload-rules 2> /dev/null
        udevadm trigger 2> /dev/null
    fi
    say "A CM108 radio interface can be used by amp-server now (plug it in again if it is in)."

    step "amp-server: its web page ($env)"
    if [[ ! -f $env ]]; then
        fresh=1
        local port password
        if [[ -n $OPT_HTTP_PORT ]]; then port=$OPT_HTTP_PORT; else
            ask port "The port of its web page" 8080 is_port; fi
        if [[ -n $OPT_HTTP_PASSWORD ]]; then password=$OPT_HTTP_PASSWORD; else
            ask_secret password "A password for the web page (user name \"user\"; Enter for none)"; fi
        {
            echo "# amp-server: its web page (the node is set up there)"
            echo "AMP_SERVER_HTTP_PORT=$port"
        } > "$env"
        [[ -n $password ]] && set_env "$env" AMP_SERVER_HTTP_PASSWORD "$password"
    else
        say "Kept as it is."
    fi
    chown root:amp-server "$env"
    chmod 640 "$env"

    step "amp-server: starting it"
    start_service amp-server
    record_version amp-server "$INSTALLED_TAG"
    local port ip
    port=$(get_env "$env" AMP_SERVER_HTTP_PORT)
    ip=$(hostname -I 2> /dev/null | awk '{print $1}')
    SUMMARY+=("amp-server $INSTALLED_TAG: set the node up at http://${ip:-this-machine}:${port:-8080}/ (node number, password, the radio interface). Open its UDP port (4569 unless you change it) to the internet.")
    [[ -f $VERSIONS_DIR/amp-hub || -f $VERSIONS_DIR/asl-parrot ]] &&
        SUMMARY+=("amp-server: amp-hub or asl-parrot is here too: give amp-server another IAX port on its web page (theirs: $(echo $(get_env /etc/amp-hub.env AMP_IAX_PORT) $(get_env /etc/asl-parrot.env AMP_IAX_PORT))).")
    (( fresh )) && [[ -z $(get_env "$env" AMP_SERVER_HTTP_PASSWORD) ]] &&
        SUMMARY+=("amp-server: its web page has no password: anyone who can reach port ${port:-8080} can change the node. Set AMP_SERVER_HTTP_PASSWORD in $env.")
}

# ----- amp-central (Python) ----------------------------------------------------------

install_amp_central() {
    local dir=/opt/amp-central cfg=/etc/amp-central.toml fresh=0
    step "amp-central: the programs it needs"
    apt_install ca-certificates curl python3 python3-aiohttp
    # (Python 3.10, ex: Ubuntu 22.04, reads its settings with tomli)
    python3 -c 'import tomllib' 2> /dev/null || apt_install python3-tomli

    step "amp-central: the release"
    local tag
    tag=$(release_tag amp-central)
    [[ -n $tag ]] || die "No release of amp-central found (https://github.com/$OWNER/amp-central/releases)."
    local file=amp-central-${tag#v}.tar.gz
    fetch "$file" "https://github.com/$OWNER/amp-central/archive/refs/tags/$tag.tar.gz"
    stop_service amp-central
    local tmp
    tmp=$(mktemp -d)
    tar -xzf "$DOWNLOAD_DIR/$file" -C "$tmp" || die "$file isn't a good tarball."
    local src
    src=$(find "$tmp" -mindepth 1 -maxdepth 1 -type d | head -1)
    [[ -d $src/amp_central ]] || die "$file doesn't hold amp_central."
    rm -rf -- "${dir:?}.new"
    mkdir -p "$dir.new"
    cp -a "$src"/. "$dir.new/"
    rm -rf -- "${dir:?}"
    mv "$dir.new" "$dir"
    rm -rf -- "${tmp:?}"
    add_user amp-central /var/lib/amp-central
    mkdir -p /var/lib/amp-central
    chown amp-central:amp-central /var/lib/amp-central
    cp "$dir/etc/amp-central.service" /etc/systemd/system/amp-central.service

    step "amp-central: settings ($cfg)"
    if [[ ! -f $cfg ]]; then
        fresh=1
        cp "$dir/etc/amp-central.toml.example" "$cfg"
        # (amp-server's web page is on 8080 by default)
        local port=8080
        [[ -f /etc/amp-server.env || -f /usr/bin/amp-server ]] && port=8090
        sed -i "s/^listen = \"127.0.0.1:8080\"/listen = \"127.0.0.1:$port\"/" "$cfg"
        say "It listens on 127.0.0.1:$port."
    else
        say "Kept as it is."
    fi
    chown root:amp-central "$cfg"
    chmod 640 "$cfg"
    local listen
    listen=$(sed -n 's/^listen = "\(.*\)"/\1/p' "$cfg" | head -1)

    step "amp-central: starting it"
    start_service amp-central
    record_version amp-central "$tag"

    if (( fresh )); then
        step "amp-central: the first user (an admin)"
        local admin
        if [[ -n $OPT_ADMIN ]]; then admin=$OPT_ADMIN; else
            ask admin "A user name for you" "" is_name; fi
        if [[ -n $admin ]]; then
            if [[ -n $OPT_ADMIN_PASSWORD ]]; then
                (cd "$dir" && printf '%s\n' "$OPT_ADMIN_PASSWORD" |
                    runuser -u amp-central -- python3 -m amp_central -c "$cfg" useradd "$admin" --role admin) \
                    || say "Couldn't add $admin."
            elif (( ! UNATTENDED )); then
                say "Its password (asked twice):"
                (cd "$dir" && runuser -u amp-central -- python3 -m amp_central -c "$cfg" useradd "$admin" --role admin) \
                    || say "Couldn't add $admin: add a user later (see the summary)."
            fi
        fi
    fi

    step "amp-central: HTTPS"
    local domain=$OPT_DOMAIN
    if [[ -z $domain ]] && [[ -f /etc/caddy/Caddyfile ]] && grep -q "reverse_proxy $listen" /etc/caddy/Caddyfile; then
        say "Caddy is set up for it already."
        SUMMARY+=("amp-central $tag: behind Caddy, as before.")
        return
    fi
    if [[ -z $domain ]] && (( ! UNATTENDED )); then
        say "Caddy can put amp-central on the internet with HTTPS (a certificate from Let's"
        say "Encrypt, renewed by itself). It needs a name (DNS) that points at this machine,"
        say "and ports 80 and 443 open to it."
        ask domain "The name (ex: central.example.com; Enter to skip)" "" is_domain_or_empty
    fi
    if [[ -n $domain ]]; then
        if apt-cache show caddy > /dev/null 2>&1; then
            apt_install caddy
            if [[ -f /etc/caddy/Caddyfile ]] && ! grep -q "^$domain {" /etc/caddy/Caddyfile; then
                cp -p /etc/caddy/Caddyfile "/etc/caddy/Caddyfile.bak-$(date +%Y%m%d-%H%M%S)"
            fi
            cat > /etc/caddy/Caddyfile <<EOF
# amp-central (written by the Ampersand installer). Caddy gets the certificate itself.
$domain {
    encode gzip
    reverse_proxy $listen
}
EOF
            (( HAVE_SYSTEMD )) && { systemctl enable caddy > /dev/null 2>&1; systemctl reload-or-restart caddy; }
            SUMMARY+=("amp-central $tag: https://$domain/ (Caddy; open TCP ports 80 and 443).")
        else
            SUMMARY+=("amp-central $tag: Caddy isn't packaged for this system: install it (https://caddyserver.com/docs/install) and use $dir/etc/Caddyfile.example with reverse_proxy $listen.")
        fi
    else
        SUMMARY+=("amp-central $tag: listening on $listen (this machine only): put a web server with HTTPS in front of it ($dir/etc/Caddyfile.example, nginx.conf.example).")
    fi
    SUMMARY+=("amp-central: add a hub with: cd $dir && sudo -u amp-central python3 -m amp_central hubadd <node> --name \"Main hub\"; add users with ... useradd <name> --role viewer|operator|admin")
}

# ----- Uninstall ---------------------------------------------------------------------

uninstall() {
    local name=$1
    [[ " ${PROGRAMS[*]} " == *" $name "* ]] || die "No program called $name."
    say "Removing $name..."
    if (( HAVE_SYSTEMD )); then
        systemctl disable --now "$name" > /dev/null 2>&1
    fi
    rm -f "/etc/systemd/system/$name.service"
    (( HAVE_SYSTEMD )) && systemctl daemon-reload
    case $name in
        amp-central) rm -rf -- /opt/amp-central ;;
        *) rm -f "/usr/bin/$name" "/usr/bin/$name-rx" ;;
    esac
    rm -rf -- "${SHARE_DIR:?}/$name"
    rm -f "$VERSIONS_DIR/$name"
    case $name in
        amp-server) rm -f /etc/udev/rules.d/99-cm108-ampersand.rules /etc/udev/hwdb.d/50-cm108-ampersand.hwdb ;;
    esac
    # Piper is shared by the hub and the parrot
    if [[ ! -f $VERSIONS_DIR/amp-hub && ! -f $VERSIONS_DIR/asl-parrot ]]; then
        rm -rf -- "${LIB_DIR:?}" "${SHARE_DIR:?}/piper"
        rm -f "$LDCONF"
        ldconfig
    fi
    if (( PURGE )); then
        rm -f "/etc/$name.env" "/etc/$name.toml"
        rm -rf -- "/var/lib/${name:?}"
        userdel "$name" 2> /dev/null
        say "$name and its settings and data are removed."
    else
        say "$name is removed. Its settings (/etc/$name.*) and data (/var/lib/$name) are kept (--purge removes them)."
    fi
}

# ----- Main --------------------------------------------------------------------------

parse_args() {
    while (( $# )); do
        case $1 in
            --install) IFS=',' read -r -a WANT <<< "${2:-}"; UNATTENDED=1; shift ;;
            --upgrade) UPGRADE_ONLY=1; UNATTENDED=1 ;;
            --check) CHECK_ONLY=1; UNATTENDED=1 ;;
            --force) FORCE=1 ;;
            --uninstall) UNINSTALL=${2:-}; shift ;;
            --purge) PURGE=1 ;;
            --version) PIN_VERSION=${2:-}; shift ;;
            --from) FROM_DIR=$(readlink -f "${2:-.}"); shift ;;
            --no-start) NO_START=1 ;;
            --node) OPT_NODE=${2:-}; shift ;;
            --password) OPT_PASSWORD=${2:-}; shift ;;
            --iax-port) OPT_IAX_PORT=${2:-}; shift ;;
            --http-port) OPT_HTTP_PORT=${2:-}; shift ;;
            --http-password) OPT_HTTP_PASSWORD=${2:-}; shift ;;
            --domain) OPT_DOMAIN=${2:-}; shift ;;
            --admin) OPT_ADMIN=${2:-}; shift ;;
            --admin-password) OPT_ADMIN_PASSWORD=${2:-}; shift ;;
            -h|--help) usage; exit 0 ;;
            *) usage; die "Unknown option $1" ;;
        esac
        shift
    done
}

choose() {
    local i n status line
    echo
    echo "What would you like to install?"
    i=0
    for n in "${PROGRAMS[@]}"; do
        i=$((i + 1))
        status=""
        local v
        v=$(installed_version "$n")
        if [[ -n $v ]]; then
            remember_tags "$n"
            if needs_upgrade "$v" "${TAG_CACHE[$n]}"; then
                status=" (installed, $v; ${TAG_CACHE[$n]} is out: choose it to upgrade it, keeping its settings)"
            else
                status=" (installed, $v, up to date: choose it to reinstall it, keeping its settings)"
            fi
        elif ! compatible "$n"; then
            status=" (not for this system: it needs $(needs "$n"))"
        fi
        echo
        echo "  $i. $n$status"
        echo "     $(describe "$n")"
    done
    echo
    while true; do
        read -r -p "Enter the numbers of the ones you want, separated by spaces (or q to quit): " line \
            || die "No answer given."
        [[ $line =~ ^[qQ] ]] && { say "Nothing installed."; exit 0; }
        WANT=()
        local ok=1 x
        for x in $line; do
            if [[ $x =~ ^[0-9]+$ ]] && (( x >= 1 && x <= ${#PROGRAMS[@]} )); then
                n=${PROGRAMS[$((x - 1))]}
                if compatible "$n"; then
                    WANT+=("$n")
                else
                    say "$n can't be installed here: it needs $(needs "$n")."
                    ok=0
                fi
            else
                say "\"$x\" isn't one of the numbers."
                ok=0
            fi
        done
        (( ok && ${#WANT[@]} )) && break
    done
}

main() {
    parse_args "$@"
    if (( CHECK_ONLY )); then
        # (reads only: no root needed)
        check_upgrades
        exit $?
    fi
    [[ $EUID -eq 0 ]] || die "Run it as root (ex: curl -fsSL $INSTALLER_URL | sudo bash)."
    detect_system
    command -v apt-get > /dev/null || die "This installer needs apt (Debian or Ubuntu)."

    echo "Ampersand installer"
    echo "This system: $OS_NAME, $ARCH."
    (( HAVE_SYSTEMD )) || echo "(systemd isn't running: programs are installed, not started)"

    if [[ -n $UNINSTALL ]]; then
        uninstall "$UNINSTALL"
        exit 0
    fi
    if (( UPGRADE_ONLY )); then
        local have tag installed=0
        for n in "${PROGRAMS[@]}"; do
            have=$(installed_version "$n")
            [[ -n $have ]] || continue
            installed=1
            remember_tags "$n"
            tag=${TAG_CACHE[$n]}
            [[ -n $tag ]] || die "Couldn't find the latest release of $n (https://github.com/$OWNER/$n/releases)."
            if (( FORCE )) || needs_upgrade "$have" "$tag"; then
                WANT+=("$n")
            else
                say "$n $have: up to date."
            fi
        done
        if (( ! ${#WANT[@]} )); then
            (( installed )) || die "Nothing is installed to upgrade."
            say "Nothing to upgrade (--force reinstalls them anyway)."
            exit 0
        fi
    elif (( ! UNATTENDED )); then
        [[ -t 0 ]] || die "No terminal to ask questions on: use --install (see --help)."
        local any=0 n
        for n in "${PROGRAMS[@]}"; do compatible "$n" && any=1; done
        if (( ! any )); then
            echo
            echo "None of the programs can be installed here:"
            for n in "${PROGRAMS[@]}"; do echo "  $n needs $(needs "$n")."; done
            exit 1
        fi
        choose
    fi

    local n
    for n in "${WANT[@]}"; do
        [[ " ${PROGRAMS[*]} " == *" $n "* ]] || die "No program called $n (they are: ${PROGRAMS[*]})."
        compatible "$n" || die "$n can't be installed here: it needs $(needs "$n") (this is $OS_NAME, $ARCH)."
    done
    SUMMARY=()
    for n in "${WANT[@]}"; do
        echo
        echo "===== $n ====="
        case $n in
            amp-hub|asl-parrot) install_node_program "$n" ;;
            amp-server) install_amp_server ;;
            amp-central) install_amp_central ;;
        esac
    done

    echo
    echo "===== Done ====="
    local s
    for s in "${SUMMARY[@]}"; do
        echo
        echo "- $s"
    done
    echo
    echo "Run this again to upgrade (the settings are kept): curl -fsSL $INSTALLER_URL | sudo bash"
}

# Piped into bash (curl ... | sudo bash) the questions can't be read from the pipe:
# the installer is fetched to a file and run from there, reading the terminal.
if [[ ! -f ${BASH_SOURCE[0]:-} ]]; then
    tmp=$(mktemp /tmp/ampersand-install.XXXXXX.sh)
    curl -fsSL "$INSTALLER_URL" -o "$tmp" || { echo "Couldn't download $INSTALLER_URL" >&2; exit 1; }
    if [[ " $* " == *" --install "* || " $* " == *" --upgrade "* || " $* " == *" --check "* || " $* " == *" --uninstall "* || ! -r /dev/tty ]]; then
        exec bash "$tmp" "$@"
    fi
    exec bash "$tmp" "$@" < /dev/tty
fi

main "$@"
