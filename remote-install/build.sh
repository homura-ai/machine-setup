#!/bin/bash
# Build a Fedora Workstation live ISO that an agent on another machine can install from
# over SSH. Needs no root. The official ISO's signed boot files stay unchanged; this adds
# one layer to its root filesystem and optional kernel arguments to its boot menu.
#   build.sh [--env FILE]        KEEP_WORK=1 keeps the work folder
set -Eeuo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
ENV_FILE=$HERE/install.env
[[ ${1:-} == --env ]] && ENV_FILE=${2:?--env needs a file}
log() { echo "[$(date +%T)] $*"; }
die() { echo "build: ERROR: $*" >&2; exit 1; }
[[ -f $ENV_FILE ]] || die "missing $ENV_FILE (copy install.env.example)"
# shellcheck source=/dev/null
source "$ENV_FILE"
for v in LIVE_HOSTNAME NEW_HOSTNAME; do [[ ${!v} =~ ^[a-z][a-z0-9-]*$ ]] || die "invalid $v"; done
[[ $NEW_USER =~ ^[a-z_][a-z0-9_-]*$ ]] || die "invalid NEW_USER"
[[ $TIMEZONE =~ ^[A-Za-z0-9_+/-]+$ && $LOCALE =~ ^[A-Za-z0-9_.@-]+$ && $KEYMAP =~ ^[A-Za-z0-9_-]+$ ]] || die "invalid TIMEZONE, LOCALE or KEYMAP"
[[ $KERNEL_ARGS =~ ^[A-Za-z0-9_.,:=\ -]*$ ]] || die "invalid KERNEL_ARGS"
[[ $DISK_MIN_GB$DISK_MAX_GB$TUNNEL_PORT =~ ^[0-9]+$ ]] || die "disk sizes and TUNNEL_PORT must be numbers"
[[ -z $TUNNEL || $TUNNEL =~ ^[A-Za-z0-9_-]+@[A-Za-z0-9.-]+$ ]] || die "invalid TUNNEL (user@server)"
[[ $NEW_FULLNAME != *[:$'\n']* ]] || die "invalid NEW_FULLNAME"

REL=${RELEASE:-45} COMPOSE=${COMPOSE:-1.4}
OUT=${OUT:-/var/tmp/remote-install}
KEYS=${KEYS:-$HOME/credentials/remote-install}
BASE_NAME=Fedora-Workstation-Live-$REL-$COMPOSE.x86_64.iso
CHECKSUM_NAME=Fedora-Workstation-$REL-$COMPOSE-x86_64-CHECKSUM
FEDORA_PATH=pub/fedora/linux/releases/$REL/Workstation/x86_64/iso
OUT_ISO=$OUT/Fedora-$REL-remote-install.iso
B=$OUT/base TOOLS=$OUT/tools-rpm W=$OUT/work
umask 022
mkdir -p "$OUT"; chmod 700 "$OUT"      # what follows holds private SSH keys
mkdir -p "$B" "$TOOLS" "$W"
need_space() { local a; a=$(df --output=avail -BG "$OUT" | tail -1 | tr -dc 0-9); [[ $a -ge $1 ]] || die "need ${1}G free in $OUT, have ${a}G"; }

log "1/7 base ISO: $BASE_NAME"
cd "$B"
[[ -f fedora.gpg ]] || curl -sSfL -o fedora.gpg https://fedoraproject.org/fedora.gpg
[[ -f $CHECKSUM_NAME ]] || curl -sSfLO "https://dl.fedoraproject.org/$FEDORA_PATH/$CHECKSUM_NAME"
gpgv --keyring ./fedora.gpg "$CHECKSUM_NAME" 2>&1 | grep -q 'Good signature from "Fedora' || die "CHECKSUM signature bad"
iso_ok() { [[ -f $BASE_NAME ]] && sha256sum -c --ignore-missing "$CHECKSUM_NAME" 2>/dev/null | grep -q "$BASE_NAME: OK"; }
if ! iso_ok; then
  need_space 4
  curl -sSfL --retry 5 -C - -o "$BASE_NAME" "https://download.fedoraproject.org/$FEDORA_PATH/$BASE_NAME"
  iso_ok || die "ISO checksum mismatch"
fi

log "2/7 tools (signed Fedora RPMs, unpacked locally)"
T=$TOOLS/root
if [[ ! -x $T/usr/bin/xorriso ]]; then
  cd "$TOOLS"
  dnf -q --disablerepo='*' --enablerepo=fedora,updates download --arch x86_64 erofs-utils erofs-fuse isomd5sum intel-qpl xorriso libisoburn libisofs libburn
  rpm -K ./*.rpm | grep -v 'digests signatures OK' && die "RPM signature check failed"
  mkdir -p root; cd root
  for f in ../*.rpm; do rpm2cpio "$f" | cpio -idm --quiet; done
fi
tool() { LD_LIBRARY_PATH=$T/usr/lib64 "$T/usr/bin/$1" "${@:2}"; }

log "3/7 keys"
mkdir -p "$KEYS"; chmod 700 "$KEYS"
[[ -f $KEYS/live_host_ed25519 ]] || ssh-keygen -q -t ed25519 -N '' -C remote-install-host -f "$KEYS/live_host_ed25519"
AUTH=$(grep -hE '^(ssh-|ecdsa-|sk-)' "$AUTHORIZED_KEYS" | awk '!seen[$2]++') || die "no public key in $AUTHORIZED_KEYS"
while read -r line; do ssh-keygen -l -f <(echo "$line") >/dev/null || die "bad public key line"; done <<<"$AUTH"
if [[ -n $TUNNEL ]]; then
  [[ -f $KEYS/tunnel_ed25519 ]] || ssh-keygen -q -t ed25519 -N '' -C remote-install-tunnel -f "$KEYS/tunnel_ed25519"
  TUNNEL_KH=$(ssh-keygen -F "${TUNNEL#*@}" -f "$HOME/.ssh/known_hosts" | awk '$2=="ssh-ed25519"{print $2" "$3; exit}')
  [[ -n $TUNNEL_KH ]] || die "no ed25519 host key for ${TUNNEL#*@} in ~/.ssh/known_hosts; connect to it once first"
fi

log "4/7 files to add"
need_space 9
S=$W/stage; rm -rf "$S"; mkdir -p "$S"
cp -a "$HERE/overlay/." "$S/"
find "$S" -type d -exec chmod 755 {} +; find "$S" -type f -exec chmod 644 {} +
R=$S/etc/remote-install
for v in LIVE_HOSTNAME NEW_HOSTNAME NEW_USER NEW_FULLNAME TIMEZONE LOCALE KEYMAP DISK_MIN_GB DISK_MAX_GB KERNEL_ARGS; do
  echo "$v=${!v}"
done > "$R/install.conf"
install -D -m 600 "$KEYS/live_host_ed25519" "$S/etc/ssh/ssh_host_ed25519_key"
install -m 644 "$KEYS/live_host_ed25519.pub" "$S/etc/ssh/ssh_host_ed25519_key.pub"
install -d "$S/etc/ssh/authorized_keys.d"
echo "$AUTH" > "$S/etc/ssh/authorized_keys.d/liveuser"
if [[ -n $TUNNEL ]]; then
  install -d -m 700 "$R/tunnel"
  install -m 600 "$KEYS/tunnel_ed25519" "$R/tunnel/id_ed25519"
  echo "${TUNNEL#*@} $TUNNEL_KH" > "$R/tunnel/known_hosts"
  # A script, because SELinux does not let systemd start /usr/bin/ssh directly.
  cat > "$S/usr/local/bin/remote-install-tunnel" <<EOF
#!/bin/bash
exec /usr/bin/ssh -N -T -F /dev/null -i /etc/remote-install/tunnel/id_ed25519 \\
  -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=yes \\
  -o UserKnownHostsFile=/etc/remote-install/tunnel/known_hosts \\
  -o ExitOnForwardFailure=yes -o ServerAliveInterval=10 -o ServerAliveCountMax=3 -o ConnectTimeout=15 \\
  -R 127.0.0.1:$TUNNEL_PORT:localhost:22 $TUNNEL
EOF
  cat > "$S/etc/systemd/system/remote-install-tunnel.service" <<'EOF'
[Unit]
Description=Reverse SSH tunnel for the remote install
Wants=network-online.target
After=network-online.target sshd.service
StartLimitIntervalSec=0
[Service]
ExecStart=/usr/local/bin/remote-install-tunnel
Restart=always
RestartSec=10
[Install]
WantedBy=multi-user.target
EOF
  ln -s /etc/systemd/system/remote-install-tunnel.service "$S/etc/systemd/system/multi-user.target.wants/"
  echo 'enable remote-install-tunnel.service' >> "$S/etc/systemd/system-preset/10-remote-install.preset"
fi
chmod 755 "$S"/usr/local/bin/*
chmod 600 "$S/etc/ssh/sshd_config.d/10-remote-install.conf"

log "5/7 root filesystem"
cd "$W"
mkdir -p mnt
unmount() { if mountpoint -q "$W/mnt"; then fusermount3 -u "$W/mnt"; fi; }
unmount; trap unmount EXIT
rm -f rootfs.erofs layer.tar
tool xorriso -osirrox on -indev "$B/$BASE_NAME" -extract /LiveOS/squashfs.img rootfs.erofs 2>/dev/null
chmod u+w rootfs.erofs
tool erofsfuse rootfs.erofs mnt 2>/dev/null
python3 -I "$HERE/mklayer.py" --stage "$S" --base-root "$W/mnt" --out layer.tar > layer.manifest
unmount
tool mkfs.erofs --quiet --incremental=data -zlzma --tar=f rootfs.erofs layer.tar
tool fsck.erofs rootfs.erofs >/dev/null
tool erofsfuse rootfs.erofs mnt 2>/dev/null
bad=$(find mnt -xdev \( -uid "$(id -u)" -o -gid "$(id -g)" -o \( -type d -perm -0002 ! -perm -1000 \) \) -printf '%M %u:%g /%P\n' | head -20)
[[ -z $bad ]] || { echo "$bad"; die "the new root filesystem has files owned by you or world-writable folders"; }
unmount

log "6/7 boot menu"
tool xorriso -osirrox on -indev "$B/$BASE_NAME" -extract /boot/grub2/grub.cfg grub.cfg 2>/dev/null
chmod u+w grub.cfg
if [[ -n $KERNEL_ARGS ]]; then sed -i -E "s|^([[:space:]]*linux[[:space:]].*)$|\1 $KERNEL_ARGS|" grub.cfg; fi

log "7/7 ISO"
rm -f "$OUT_ISO"
tool xorriso -indev "$B/$BASE_NAME" -outdev "$OUT_ISO" -boot_image any replay \
  -map rootfs.erofs /LiveOS/squashfs.img -map grub.cfg /boot/grub2/grub.cfg > xorriso.log 2>&1 || { tail -5 xorriso.log; die "xorriso failed"; }
tool implantisomd5 --force "$OUT_ISO" >/dev/null
tool checkisomd5 "$OUT_ISO" >/dev/null 2>&1 || die "checkisomd5 failed"
chmod 600 "$OUT_ISO"
(cd "$OUT" && sha256sum "$(basename "$OUT_ISO")" | tee "$OUT_ISO.sha256")
[[ -n ${KEEP_WORK:-} ]] || rm -rf "$W"

HOSTKEY=$(cut -d' ' -f1,2 "$KEYS/live_host_ed25519.pub")
if [[ -n $TUNNEL ]]; then
  cat <<EOF

Allow the tunnel key on the server, in the authorized_keys file of ${TUNNEL%@*}:
  restrict,port-forwarding,permitlisten="127.0.0.1:$TUNNEL_PORT",permitopen="127.0.0.1:1",command="/bin/false" $(cat "$KEYS/tunnel_ed25519.pub")
Pin the live system on this machine (~/.ssh/known_hosts):
  [127.0.0.1]:$TUNNEL_PORT $HOSTKEY
Connect:  ssh -J $TUNNEL -p $TUNNEL_PORT liveuser@127.0.0.1
EOF
else
  cat <<EOF

Pin the live system on this machine (~/.ssh/known_hosts):
  $LIVE_HOSTNAME.local $HOSTKEY
Connect:  ssh liveuser@$LIVE_HOSTNAME.local
EOF
fi
