#!/usr/bin/env bash
# Runs as root inside the container (host-setup.sh pipes it in). Args: USER SSH_PUBLIC_KEY
set -euo pipefail
user=$1 key=$2
for _ in {1..30}; do getent hosts mirrors.fedoraproject.org >/dev/null && break; sleep 1; done
dnf -y -q --setopt=install_weak_deps=False install openssh-server sudo git rsync tmux jq \
    python3 podman passt crun fuse-overlayfs \
    procps-ng which hostname findutils fuse-libs gtk3 nss alsa-lib libXScrnSaver mesa-libgbm
rpm -a --setcaps      # the downloaded image lacks file capabilities, which rootless Podman needs
id "$user" >/dev/null 2>&1 || useradd -m -u 1000 -s /bin/bash "$user"
usermod --add-subuids 524288-589823 --add-subgids 524288-589823 "$user"
echo "$user ALL=(ALL) NOPASSWD: ALL" > /etc/sudoers.d/90-agent
chmod 440 /etc/sudoers.d/90-agent
home=$(getent passwd "$user" | cut -d: -f6)
install -d -m 700 -o "$user" -g "$user" "$home/.ssh"
touch "$home/.ssh/authorized_keys"
grep -qxF "$key" "$home/.ssh/authorized_keys" || echo "$key" >> "$home/.ssh/authorized_keys"
chown "$user:$user" "$home/.ssh/authorized_keys"; chmod 600 "$home/.ssh/authorized_keys"
printf 'PasswordAuthentication no\nPermitRootLogin no\n' > /etc/ssh/sshd_config.d/10-agent.conf
systemctl enable --now sshd
loginctl enable-linger "$user"      # user services run without a login
