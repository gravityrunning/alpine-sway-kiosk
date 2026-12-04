#!/bin/sh

# Sets up a minimal sway desktop that launches a web browser

set -eu

[ "$(id -u)" = 0 ] || exit 1

log() { printf '[setup] %s\n' "$*"; }

log "installing minimal desktop and browser"
setup-apkrepos -o

# Browser, change if desired
apk add firefox

apk add sway elogind polkit-elogind dbus eudev udev-init-scripts font-dejavu

# Copied from setup-wayland-base
setup-devd udev
rc-update add elogind default
rc-update add dbus default
rc-update add cgroups default

log "installing greetd"
apk add greetd
mkdir -p /etc/greetd
cat >/etc/greetd/config.toml <<'EOF'
[terminal]
vt = 1

[default_session]
user = "kiosk"
command = "/usr/bin/dbus-run-session /usr/bin/sway"
EOF

log "writing /etc/pam.d/greetd"
cat >/etc/pam.d/greetd <<'EOF'
session required pam_elogind.so
EOF

log "enabling greetd at boot"
rc-update add greetd default

log "setting up user account and paths"
if ! id kiosk >/dev/null 2>&1; then
    adduser -D -s /bin/sh kiosk
fi
mkdir -p /home/kiosk/.mozilla/firefox/kiosk
chmod 700 /home/kiosk/.mozilla/firefox/kiosk

log "setting up sway config"
mkdir -p "/home/kiosk/.config/sway"
cat >"/home/kiosk/.config/sway/config" <<'EOF'
output * mode 1920x1080
default_border none

exec sh -c 'while :; do MOZ_ENABLE_WAYLAND=1 firefox >> $HOME/ff.log 2>&1; sleep 2; done'
EOF

log "fixing user perms"
chown -R kiosk:kiosk /home/kiosk

confirm() {
    _prompt="$1" _default="$2"
    printf '%s [%s]: ' "$_prompt" "$_default"
    read _ans || _ans=""
    [ -z "$_ans" ] && _ans="$_default"
    case "$_ans" in
        y|Y|yes|YES) return 0 ;;
        *) return 1 ;;
    esac
}

# security
if confirm "Configure system security?" y; then
    log "installing chrony with NTS"
    apk add chrony-nts
    cat >/etc/chrony/chrony.conf <<'EOF'
confdir /etc/chrony/conf.d

server time.cloudflare.com iburst nts
server ohio.time.system76.com iburst nts
server oregon.time.system76.com iburst nts
server virginia.time.system76.com iburst nts

sourcedir /etc/chrony/sources.d
driftfile /var/lib/chrony/chrony.drift
ntsdumpdir /var/lib/chrony
logdir /var/log/chrony
maxupdateskew 100.0
rtcsync
makestep 1.0 3
cmdport 0
EOF
    rc-update add chronyd default
    rc-service chronyd start

    log "setting up dnscrypt-proxy"
    apk add dnscrypt-proxy dnscrypt-proxy-openrc
    # Set DNS resolvers to cloudflare and quad9
    sed -i "s/^# server_names.*/server_names = ['cloudflare', 'quad9']/" /etc/dnscrypt-proxy/dnscrypt-proxy.toml   
    # Prevent udhcpc from clobbering resolv.conf
    mkdir -p /etc/udhcpc
    echo 'RESOLV_CONF="no"' > /etc/udhcpc/udhcpc.conf
    echo "nameserver 127.0.0.1" > /etc/resolv.conf
    rc-update add dnscrypt-proxy boot
    rc-service dnscrypt-proxy start
fi
