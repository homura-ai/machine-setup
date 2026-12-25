#!/usr/bin/env bash
# Run on the host after host-setup.sh. Fails if the container can reach what it should not.
#   check-isolation.sh NAME [LAN_IP:PORT ...]
# Pass at least one LAN address that the host itself can reach, such as your router's web page.
set -uo pipefail
name=${1:?container name}; shift
fail=0
in_c() { sudo incus exec "$name" -- "$@"; }
tcp() { in_c timeout 4 bash -c "exec 3<>/dev/tcp/$1/$2" 2>/dev/null; }
ok() { echo "ok    $1"; }
bad() { echo "FAIL  $1"; fail=1; }
if in_c curl -sfm 15 -o /dev/null https://fedoraproject.org; then ok 'internet works'; else bad 'no internet'; fi
# Probe a listener on every host address, so a closed port cannot look like a block.
python3 -m http.server 18999 --bind 0.0.0.0 --directory "$(mktemp -d)" >/dev/null 2>&1 & srv=$!
trap 'kill $srv 2>/dev/null' EXIT
sleep 1
for ip in $(hostname -I); do
    [[ $ip == *:* ]] && continue
    timeout 4 bash -c "exec 3<>/dev/tcp/$ip/18999" 2>/dev/null || { bad "test listener not up on $ip"; continue; }
    if tcp "$ip" 18999; then bad "container reached host at $ip"; else ok "host blocked at $ip"; fi
done
for t in "$@"; do
    timeout 4 bash -c "exec 3<>/dev/tcp/${t%:*}/${t##*:}" 2>/dev/null || { bad "host cannot reach $t, so it proves nothing"; continue; }
    if tcp "${t%:*}" "${t##*:}"; then bad "container reached $t"; else ok "LAN blocked: $t"; fi
done
(($#)) || echo 'note  no LAN address given; LAN block not tested'
root=$(in_c awk '$1==0{print $2; exit}' /proc/self/uid_map) || root=
if [[ $root =~ ^[1-9][0-9]*$ ]]; then ok 'container root is unprivileged on the host'; else bad 'container is privileged, or its ID map is unreadable'; fi
mounts=$(in_c findmnt -rno SOURCE,TARGET) || mounts=
if [[ -z $mounts ]]; then bad 'could not list mounts'
elif grep -E '/home|/run/user' <<<"$mounts" | grep -v tmpfs; then bad 'host home or session mounted'
else ok 'no host home or session mounted'; fi
exit $fail
