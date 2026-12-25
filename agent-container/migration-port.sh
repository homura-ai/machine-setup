#!/usr/bin/env bash
# Open or close an SSH port on this host that leads into the container.
# It stays open, also after a reboot, until you run close.
#   migration-port.sh NAME open|close [PORT]
set -euo pipefail
name=${1:?container name}; port=${3:-2222}
case ${2:-} in
    open)
        sudo incus config device add "$name" migrate proxy "listen=tcp:0.0.0.0:$port" connect=tcp:127.0.0.1:22
        sudo firewall-cmd --add-port="$port/tcp"
        echo "Port $port stays open, also after a reboot, until: $0 $name close $port" ;;
    close)
        sudo incus config device remove "$name" migrate
        sudo firewall-cmd --remove-port="$port/tcp" ;;
    *) echo 'Usage: migration-port.sh NAME open|close [PORT]' >&2; exit 2 ;;
esac
