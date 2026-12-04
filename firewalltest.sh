log "installing nftables"
apk add nftables

cat >/etc/nftables.nft <<'EOF'
#!/sbin/nft -f
# Kiosk egress firewall: default deny
# kiosk (uid 1000) -> browser traffic only
# root -> apk updates/upgrades, package tooling
# everything else -> nothing

flush ruleset

table inet filter {

    chain input {
        type filter hook input priority 0; policy drop;

        iifname "lo" accept

        # established/related inbound is allowed
        ct state established,related accept

        # DHCP client: replies come from port 67 to local port 68
        udp sport 67 udp dport 68 accept

        # ICMP: keep fragmentation-needed (path MTU discovery) alive
        icmp type destination-unreachable accept

        # rate-limited audit trail of blocked inbound
        limit rate 5/minute counter log prefix "nft-drop-in: "
        counter drop
    }

    chain forward {
        type filter hook forward priority 0; policy drop;
    }

    chain output {
        type filter hook output priority 0; policy drop;

        oifname "lo" accept

        ct state established,related accept

        # DHCP: broadcast + unicast renewals to any server port 67
        udp dport 67 accept

        # DNS to system resolver
        udp dport 53 accept
        tcp dport 53 accept

        # chrony/NTP
        meta skuid chrony tcp dport 4460 accept
        meta skuid chrony udp dport 123 accept

        # kiosk user: browser traffic incl. QUIC
        meta skuid 1000 tcp dport { 80, 443 } accept
        meta skuid 1000 udp dport 443 accept

        # root: apk updates, upgrades (branch bump = same ports, new repo URL)
        meta skuid 0 tcp dport { 80, 443 } accept

        # rate-limited audit trail of blocked egress
        limit rate 5/minute counter log prefix "nft-drop-out: "
        counter drop
    }
}
EOF

log "enabling nftables at boot"
rc-update add nftables default
rc-service nftables start
