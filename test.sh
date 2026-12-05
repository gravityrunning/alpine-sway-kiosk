#!/bin/sh

# Sets up a minimal sway desktop that launches a web browser

set -eu

[ "$(id -u)" = 0 ] || exit 1

log() { printf '[setup] %s\n' "$*"; }

log "installing minimal desktop and browser"
setup-apkrepos -o
sed -i 's|http://dl-cdn.alpinelinux.org|https://dl-cdn.alpinelinux.org|g' /etc/apk/repositories

apk add weston elogind polkit-elogind dbus eudev udev-init-scripts font-dejavu

setup-devd udev
rc-update add elogind default
rc-update add dbus default
rc-update add cgroups default

log "installing greetd"
apk add greetd
mkdir -p /etc/greetd
cat >/etc/greetd/config.toml <<'EOF'
[terminal]
vt = 2

[default_session]
user = "kiosk"
command = "/usr/bin/dbus-run-session /usr/local/bin/kiosk-session"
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

log "setting up weston config"
apk add breeze-gtk breeze-cursors font-noto font-noto-cjk
mkdir -p "/home/kiosk/.config/weston"
cat >"/home/kiosk/.config/weston/weston.ini" <<'EOF'
[keyboard]
xkb-layout=us

[libinput]
enable-tap=true

[cursor]
name=breeze_cursors
size=24

[output]
name=Virtual-1
mode=1920x1080
EOF

log "creating kiosk session"
cat >/usr/local/bin/kiosk-session <<'EOF'
#!/bin/sh
weston --shell=kiosk-shell.so &
until [ -S "$XDG_RUNTIME_DIR/wayland-0" ]; do
    sleep 0.1
done
export WAYLAND_DISPLAY=wayland-0 MOZ_ENABLE_WAYLAND=1
while :; do firefox >> $HOME/ff.log 2>&1; sleep 2; done
EOF
chmod +x /usr/local/bin/kiosk-session

log "fixing user perms"
chown -R kiosk:kiosk /home/kiosk
