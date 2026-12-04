log "installing nftables"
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

        # chrony/NTP
        meta skuid chrony tcp dport 4460 ct state new accept
        meta skuid chrony udp dport 123 ct state new accept

        # user: Browser + QUIC
        meta skuid 1000 tcp dport { 80, 443 } ct state new accept
        meta skuid 1000 udp dport 443 ct state new accept

        # root: apk
        meta skuid 0 tcp dport { 80, 443 } ct state new accept

        # rate-limited audit trail of blocked egress
        limit rate 5/minute burst 10 packets counter log prefix "nft-drop-out: "
        counter drop
    }
}
EOF

log "enabling nftables at boot"
rc-update add nftables boot
rc-service nftables start
