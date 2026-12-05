#!/bin/sh

# Sets up a minimal KWin Wayland kiosk that launches a web browser

set -eu

[ "$(id -u)" = 0 ] || exit 1

log() { printf '[setup] %s\n' "$*"; }

log "installing minimal desktop and browser"
setup-apkrepos -o
sed -i 's|http://dl-cdn.alpinelinux.org|https://dl-cdn.alpinelinux.org|g' /etc/apk/repositories

# Browser
apk add firefox

apk add kwin qt6-qtwayland xwayland elogind polkit-elogind dbus eudev udev-init-scripts font-dejavu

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

log "setting up kwin config"
apk add breeze-gtk breeze-cursors font-noto font-noto-cjk
mkdir -p /home/kiosk/.config
cat >/home/kiosk/.config/kcminputrc <<'EOF'
[Mouse]
cursorTheme=breeze_cursors
cursorSize=24
EOF
cat >/home/kiosk/.config/kwinrc <<'EOF'
[Compositor]
OpenGLInBuffer=0
RenderingBackend=opengl

[Desktop]
Wallpaper=

[Effect-Blur]
Enabled=false

[Effect-Fade]
Enabled=false

[Effect-Minimize]
Enabled=false

[Effect-ScreenEdge]
Enabled=false

[Windows]
FocusPolicy=FocusFollowsMouse
EOF

log "writing session launcher"
cat >/usr/local/bin/kiosk-session <<'EOF'
#!/bin/sh
kwin_wayland --drm --no-lockscreen &
compositor=$!

# Wait for the Wayland socket to appear
i=0
while [ ! -S "$XDG_RUNTIME_DIR/wayland-0" ] && [ "$i" -lt 50 ]; do
    sleep 0.2
    i=$((i + 1))
done
export WAYLAND_DISPLAY=wayland-0
export XCURSOR_THEME=breeze_cursors
export XCURSOR_SIZE=24

while :; do
    MOZ_ENABLE_WAYLAND=1 firefox --kiosk "https://example.com" \
        >>"$HOME/ff.log" 2>&1
    sleep 2
done

kill $compositor 2>/dev/null
EOF
chmod +x /usr/local/bin/kiosk-session

log "fixing user perms"
chown -R kiosk:kiosk /home/kiosk   
