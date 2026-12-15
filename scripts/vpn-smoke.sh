#!/bin/sh
set -eu
host=$1
stop_openvpn() {
    if [ -f /tmp/openvpn.pid ]; then kill "$(cat /tmp/openvpn.pid)" 2>/dev/null || true; fi
}
trap stop_openvpn EXIT
openvpn --config /test/client.ovpn --disable-dco --connect-retry 3 8 --connect-retry-max 3 \
    --daemon --writepid /tmp/openvpn.pid --log /tmp/openvpn.log
for attempt in $(seq 1 30); do
    if grep -q 'Initialization Sequence Completed' /tmp/openvpn.log; then break; fi
    sleep 2
done
if ! grep -q 'Initialization Sequence Completed' /tmp/openvpn.log; then
    tail -30 /tmp/openvpn.log >&2
    exit 1
fi
echo VPN_TUNNEL=PASS
ip route get "$host" | grep 'dev tun'
install -m 0600 /test/identity /tmp/test-identity
timeout 50 ssh -i /tmp/test-identity -o BatchMode=yes -o IdentitiesOnly=yes -o IdentityAgent=none \
    -o StrictHostKeyChecking=yes -o UserKnownHostsFile=/test/known_hosts \
    -o ConnectTimeout=8 "claude@$host" \
    'test "$(id -un)" = claude && test "$(findmnt -n -o TARGET -T /srv/claude/workspace)" = /srv/claude && claude --version && printf "\nSSH_AND_WORKSPACE_MOUNT=PASS\n"'
