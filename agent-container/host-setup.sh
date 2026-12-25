#!/usr/bin/env bash
# Create an isolated agent container on this Fedora machine. Run as your normal user.
#   host-setup.sh [--dry-run] [--env FILE]
# Safe to rerun: existing pieces are kept and settings are applied again.
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
dry=false
env_file=$here/container.env
while (($#)); do
    case $1 in
        --dry-run) dry=true; shift ;;
        --env) env_file=${2:?--env needs a file}; shift 2 ;;
        *) echo 'Usage: host-setup.sh [--dry-run] [--env FILE]' >&2; exit 2 ;;
    esac
done
if [[ ! -f $env_file ]]; then
    $dry || { echo "Missing $env_file (copy container.env.example)" >&2; exit 2; }
    env_file=$here/container.env.example
fi
# shellcheck source=/dev/null
source "$env_file"
[[ $NAME =~ ^[a-z][a-z0-9-]*$ && $AGENT_USER =~ ^[a-z_][a-z0-9_-]*$ ]] || { echo 'Invalid NAME or AGENT_USER' >&2; exit 2; }
bridge=agentbr0
zone=agents
run() { printf '+ '; printf '%q ' "$@"; echo; if ! $dry; then "$@"; fi; }
inc() { run sudo incus "$@"; }
have() { ! $dry && sudo incus "$@" >/dev/null 2>&1; }
fw() { run sudo firewall-cmd --permanent "$@"; }

if ! $dry; then
    grep -q '^ID=fedora$' /etc/os-release || { echo 'This script supports Fedora only' >&2; exit 1; }
    [[ -f $SSH_KEY ]] || { echo "Missing SSH public key $SSH_KEY" >&2; exit 1; }
    findmnt -no SOURCE / | grep -q /dev/mapper/ || echo 'WARNING: / does not look encrypted.' >&2
fi

run sudo dnf -y install incus incus-client firewalld
# Unprivileged containers map their users into this range. The wide map leaves
# room for rootless Podman inside the container.
if $dry || ! grep -q '^root:' /etc/subuid; then
    run sudo usermod --add-subuids 1000000-1000999999 --add-subgids 1000000-1000999999 root
fi

# Network rules go in before the container exists.
run sudo systemctl enable --now firewalld
if $dry || ! sudo firewall-cmd --permanent --get-zones | grep -qw "$zone"; then
    fw --new-zone="$zone"
fi
if $dry || ! sudo firewall-cmd --permanent --get-policies | grep -qw agents-out; then
    fw --new-policy=agents-out
fi
fw --zone="$zone" --set-target=REJECT          # nothing on this machine is reachable...
fw --zone="$zone" --add-service=dhcp           # ...except address assignment
fw --zone="$zone" --add-service=dns            # and name lookup
fw --zone="$zone" --add-interface="$bridge"
fw --policy=agents-out --add-ingress-zone="$zone"
fw --policy=agents-out --add-egress-zone=ANY
fw --policy=agents-out --set-target=ACCEPT     # internet
for net in 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 100.64.0.0/10 169.254.0.0/16; do
    fw --policy=agents-out --add-rich-rule="rule family=ipv4 destination address=$net reject"
done
fw --policy=agents-out --add-rich-rule="rule family=ipv6 destination address=::/0 reject"
run sudo firewall-cmd --reload

run sudo systemctl enable --now incus.socket incus.service incus-startup.service
have storage show agents || inc storage create agents btrfs source=/var/lib/incus/storage-pools/agents
if have network show "$bridge"; then :; else
    inc network create "$bridge" "ipv4.address=$SUBNET" ipv4.nat=true ipv6.address=none
fi
if ! have config show "$NAME"; then
    inc init "images:fedora/$FEDORA_VERSION" "$NAME" --no-profiles --storage agents --network "$bridge"
fi
inc config set "$NAME" \
    "limits.memory=$MEMORY" "limits.cpu.priority=$CPU_PRIORITY" \
    security.privileged=false security.nesting=true security.idmap.size=2000000 \
    boot.autostart=true
device() {
    local dev=$1 wanted=$2; shift 2
    if have config device get "$NAME" "$dev" type; then
        [[ $wanted == true ]] || inc config device remove "$NAME" "$dev"
    elif [[ $wanted == true ]]; then
        inc config device add "$NAME" "$dev" "$@"
    fi
}
device kvm "$KVM" unix-char source=/dev/kvm path=/dev/kvm mode=0666
device gpu "$GPU" gpu mode=0666
if $dry || [[ $(sudo incus list "$NAME" -f csv -c s) != RUNNING ]]; then inc start "$NAME"; fi
echo "+ container-setup.sh inside $NAME"
if ! $dry; then
    for _ in {1..30}; do sudo incus exec "$NAME" -- systemctl is-active -q dbus-broker 2>/dev/null && break; sleep 1; done
    sudo incus exec "$NAME" -- bash -s -- "$AGENT_USER" "$(cat "$SSH_KEY")" < "$here/container-setup.sh"
fi
echo "Done. Shell: sudo incus exec $NAME -- su - $AGENT_USER"
