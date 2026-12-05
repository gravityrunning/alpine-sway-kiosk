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

# KWin pulls in kwayland, qt6-qtwayland, etc.
apk add kwin elogind polkit-elogind dbus eudev udev-init-scripts font-dejavu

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
command = "/usr/bin/dbus-run-session /usr/bin/kwin_wayland"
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

log "setting up KWin config and autostart"
apk add breeze-gtk breeze-cursors font-noto font-noto-cjk
mkdir -p /home/kiosk/.config/autostart

# KWin config: disable effects, set output mode
cat >"/home/kiosk/.config/kwinrc" <<'EOF'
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

[Script]
Enabled=
EOF

# Autostart: browser in a respawn loop
cat >"/home/kiosk/.config/autostart/kiosk-browser.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Kiosk Browser
Exec=/home/kiosk/kiosk-browser.sh
EOF

# Autostart: apply GTK/cursor theme
cat >"/home/kiosk/.config/autostart/kiosk-theme.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Kiosk Theme
Exec=/home/kiosk/kiosk-theme.sh
EOF

cat >"/home/kiosk/kiosk-browser.sh" <<'EOF'
#!/bin/sh
while :; do
    MOZ_ENABLE_WAYLAND=1 firefox >> "$HOME/ff.log" 2>&1
    sleep 2
done
EOF
chmod +x /home/kiosk/kiosk-browser.sh

cat >"/home/kiosk/kiosk-theme.sh" <<'EOF'
#!/bin/sh
gsettings set org.gnome.desktop.interface gtk-theme 'Breeze'
gsettings set org.gnome.desktop.interface icon-theme 'Breeze'
gsettings set org.gnome.desktop.interface cursor-theme 'breeze_cursors'
gsettings set org.gnome.desktop.interface cursor-size 24
EOF
chmod +x /home/kiosk/kiosk-theme.sh

log "fixing user perms"
chown -R kiosk:kiosk /home/kiosk   
