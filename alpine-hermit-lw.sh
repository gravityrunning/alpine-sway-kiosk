#!/bin/sh

# Sets up a minimal virtualized desktop that launches a web browser

# **Housekeeping**
set -eu
[ "$(id -u)" = 0 ] || exit 1
log() { printf '[setup] %s\n' "$*"; }
echo "Hermit Box" > /etc/motd

# **Enable community repositories, set apk to use HTTPS, install base programs**
log "installing minimal desktop and browser"
setup-apkrepos -o
sed -i 's|http://dl-cdn.alpinelinux.org|https://dl-cdn.alpinelinux.org|g' /etc/apk/repositories
apk add \
    librewolf \
    kwin \
    elogind polkit-elogind dbus eudev udev-init-scripts font-dejavu

# **From setup-wayland-base**
setup-devd udev
rc-update add elogind default
rc-update add dbus default
rc-update add cgroups default

# **Setup greetd**
log "installing greetd"
apk add greetd
mkdir -p /etc/greetd
cat >/etc/greetd/config.toml <<'EOF'
[terminal]
vt = 2

[default_session]
user = "hermit"
command = "/usr/bin/dbus-run-session /usr/local/bin/hermit-session"
EOF

log "writing /etc/pam.d/greetd"
cat >/etc/pam.d/greetd <<'EOF'
session required pam_elogind.so
EOF

log "enabling greetd at boot"
rc-update add greetd default

# **User account and browser baseline**
log "setting up user account and paths"
ff_profile="${FF_PROFILE:-}"
if [ -z "$ff_profile" ]; then
    ff_profile="$(od -An -N8 -tx4 /dev/urandom | tr -d ' \t\n')"
fi
if ! id hermit >/dev/null 2>&1; then
    adduser -D -s /bin/sh hermit
fi
mkdir -p /home/hermit/.librewolf/firefox/"$ff_profile"
chmod 700 /home/hermit/.librewolf/firefox/"$ff_profile"
cat >/home/hermit/.librewolf/firefox/profiles.ini <<EOF
[General]
StartWithLastProfile=1

[Profile0]
Name=default
IsRelative=1
Path=$ff_profile
Default=1
EOF

# **System Environment**
log "setting up environment config"
apk add breeze-gtk breeze-cursors font-noto font-noto-cjk
mkdir -p /home/hermit/.config
cat >/home/hermit/.config/kcminputrc <<'EOF'
[Mouse]
cursorTheme=breeze_cursors
cursorSize=24
EOF
cat >/home/hermit/.config/kwinrc <<'EOF'
[Plugins]
shakecursorEnabled=false
EOF

# **Session Launcher**
cat >/usr/local/bin/hermit-session <<'EOF'
#!/bin/sh
# Can help with ghosting
# export KWIN_FORCE_SW_CURSOR=1
export KWIN_DRM_NO_AMS=1
kwin_wayland --no-lockscreen & compositor=$!
trap 'kill $compositor 2>/dev/null' EXIT INT TERM

export WAYLAND_DISPLAY=wayland-0
export XCURSOR_THEME=breeze_cursors
export XCURSOR_SIZE=24

i=0
until [ -S "$XDG_RUNTIME_DIR/wayland-0" ] || [ "$i" -ge 50 ]; do
    kill -0 "$compositor" 2>/dev/null || exit 1
    sleep 0.2
    i=$((i + 1))
done
[ -S "$XDG_RUNTIME_DIR/wayland-0" ] || exit 1

ff_profile="$(sed -n 's/^Path=//p' "$HOME/.librewolf/firefox/profiles.ini" | head -n1)"

while kill -0 "$compositor" 2>/dev/null; do
    MOZ_ENABLE_WAYLAND=1 firefox --profile "$HOME/.librewolf/firefox/$ff_profile"
    sleep 2
done
EOF
chmod +x /usr/local/bin/hermit-session

log "fixing user perms"
chown -R hermit:hermit /home/hermit

confirm() {
    _prompt="$1" _default="$2"
    printf '%s [y|n] (%s): ' "$_prompt" "$_default"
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

    log "setting up default-deny firewall"
    apk add nftables
    cat >/etc/nftables.nft <<'EOF'
# Egress firewall: default deny
# (uid 1000) -> browser traffic only
# root -> apk updates/upgrades, package tooling
# everything else -> nothing

flush ruleset

table inet filter {

    chain input {
        type filter hook input priority 0; policy drop;

        iif "lo" accept
        ct state invalid drop
        ct state established,related accept

        # DHCP
        udp sport 67 udp dport 68 accept

        # ICMP: keep fragmentation-needed (path MTU discovery) alive
        icmp type destination-unreachable accept

        # rate-limited audit trail of blocked inbound
        limit rate 5/minute burst 10 packets counter log prefix "nft-drop-in: "
        counter drop
    }

    chain forward {
        type filter hook forward priority 0; policy drop;
    }

    chain output {
        type filter hook output priority 0; policy drop;

        oif "lo" accept
        ct state invalid drop
        ct state established,related accept

        # DHCP
        udp dport 67 accept

        # DNSCrypt
        meta skuid dnscrypt tcp dport 443 ct state new accept
        meta skuid dnscrypt udp dport 443 ct state new accept

        # chrony/NTP
        meta skuid chrony tcp dport 4460 ct state new accept
        meta skuid chrony udp dport 123 ct state new accept

        # user: Browser + QUIC
        meta skuid 1000 tcp dport 443 ct state new accept
        meta skuid 1000 udp dport 443 ct state new accept

        # root: apk
        meta skuid 0 tcp dport 443 ct state new accept

        # rate-limited audit trail of blocked egress
        limit rate 5/minute burst 10 packets counter log prefix "nft-drop-out: "
        counter drop
    }
}
EOF
    rc-update add nftables boot
    rc-service nftables start

    log "hardening sysctl"
    cat >/etc/sysctl.d/99-security.conf <<'EOF'
# Kernel
kernel.kptr_restrict = 2
kernel.unprivileged_bpf_disabled = 1
net.core.bpf_jit_harden = 2
kernel.yama.ptrace_scope = 2
kernel.kexec_load_disabled = 1
kernel.dmesg_restrict = 1
kernel.core_pattern = |/bin/false
kernel.sysrq = 0
kernel.randomize_va_space = 2

# Filesystem
fs.suid_dumpable = 0
fs.protected_hardlinks = 1
fs.protected_symlinks = 1
fs.protected_fifos = 2
fs.protected_regular = 2

# Networking
net.ipv4.ip_forward = 0
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.all.send_redirects = 0
net.ipv4.conf.all.accept_source_route = 0
net.ipv4.conf.all.log_martians = 1
net.ipv4.icmp_echo_ignore_broadcasts = 1
net.ipv4.icmp_ignore_bogus_error_responses = 1
net.ipv4.tcp_syncookies = 1
EOF

    log "hardening /tmp"
    echo 'tmpfs /tmp tmpfs nosuid,nodev,noexec 0 0' >> /etc/fstab

    log "setting up automatic updates"
    cat >/usr/local/bin/autoupdate <<'EOF'
#!/bin/sh
apk update >> /var/log/autoupdate.log 2>&1
apk upgrade >> /var/log/autoupdate.log 2>&1

cur="$(cut -d. -f1,2 /etc/alpine-release)"
latest="$(wget -qO- "https://dl-cdn.alpinelinux.org/alpine/latest-stable/releases/x86_64/latest-releases.yaml" \
    | awk '/^[[:space:]]*version:/ {sub(/^.*: */,""); print; exit}' \
    | cut -d. -f1,2)"

if [ -n "$latest" ] && [ "$cur" != "$latest" ]; then
    sed -Ei "s|v[0-9]+\.[0-9]+|v$latest|g" /etc/apk/repositories
    apk add --upgrade apk-tools >> /var/log/autoupdate.log 2>&1
    apk upgrade --available >> /var/log/autoupdate.log 2>&1
    sync
fi
EOF
    chmod +x /usr/local/bin/autoupdate
    grep -q '^::shutdown:/usr/local/bin/autoupdate' /etc/inittab || \
        sed -i '/^::shutdown:\/sbin\/openrc shutdown/i ::shutdown:/usr/local/bin/autoupdate' /etc/inittab
fi

if confirm "Configure for virtual machine?" y; then
    apk add linux-firmware-none
    apk del linux-firmware
fi

if confirm "Reboot now?" y; then
    reboot
fi
