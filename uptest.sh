arch="$(uname -m)"
cur="$(cut -d. -f1,2 /etc/alpine-release)"
latest="$(wget -qO- "https://dl-cdn.alpinelinux.org/alpine/latest-stable/releases/$arch/latest-releases.yaml" \
    | awk -F': *' '/^version:/{print $2; exit}' | cut -d. -f1,2)"

if [ -n "$latest" ] && [ "$cur" != "$latest" ]; then
    sed -Ei "s|v[0-9]+\.[0-9]+|v$latest|g" /etc/apk/repositories
    apk update && apk add --upgrade apk-tools && apk upgrade --available
    sync
fi
