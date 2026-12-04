arch="$(uname -m)"
cur="$(cut -d. -f1,2 /etc/alpine-release)"
latest="$(wget -qO- "https://dl-cdn.alpinelinux.org/alpine/latest-stable/releases/x86_64/latest-releases.yaml" \
    | awk '/^[[:space:]]*version:/ {sub(/^.*: */,""); print; exit}' \
    | cut -d. -f1,2)"

echo "[relupgrade] current: $cur, latest stable: ${latest:-unknown}"

if [ -z "$latest" ]; then
    echo "[relupgrade] could not fetch latest version, skipping"
    exit 1
fi

if [ "$cur" = "$latest" ]; then
    echo "[relupgrade] up to date, nothing to do"
else
    echo "[relupgrade] new branch detected, upgrading"
    sed -Ei "s|v[0-9]+\.[0-9]+|v$latest|g" /etc/apk/repositories
    if apk update && apk add --upgrade apk-tools && apk upgrade --available; then
        echo "[relupgrade] upgrade complete: $cur -> $latest"
    else
        echo "[relupgrade] apk failed, repos now point at v$latest -- check /etc/apk/repositories"
        exit 1
    fi
    sync
    echo "[relupgrade] synced, safe to reboot"
fi
