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
# SSH_KEY has its own file, so a rerun replaces it and leaves the user's own keys alone.
echo "$key" > /etc/ssh/agent_key
chmod 644 /etc/ssh/agent_key
printf '%s\n' 'PasswordAuthentication no' 'PermitRootLogin no' \
    'AuthorizedKeysFile .ssh/authorized_keys /etc/ssh/agent_key' > /etc/ssh/sshd_config.d/10-agent.conf
systemctl enable sshd
systemctl restart sshd
loginctl enable-linger "$user"      # user services run without a login
