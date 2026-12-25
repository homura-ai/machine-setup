#!/bin/bash
# Try the ISO in a virtual machine: UEFI Secure Boot, the ISO as a USB stick, an empty
# 1 TB NVMe disk (serial TESTNVME1000). Never touches real disks.
#   test-vm.sh start            boot the stick      (OTHER_USB=1 adds a second USB disk)
#   test-vm.sh boot             boot the installed disk, without the stick
#   test-vm.sh type TEXT        type TEXT and Enter (lowercase letters, digits and -)
#   test-vm.sh shot FILE.png    save the screen
#   test-vm.sh stop
# SSH: ssh -p 2224 liveuser@127.0.0.1    Settings: OUT (as in build.sh), MEM (MiB)
set -euo pipefail
OUT=${OUT:-/var/tmp/remote-install}
D=$OUT/vm OVMF=/usr/share/edk2/ovmf
ISO=${ISO:-$(ls "$OUT"/Fedora-*-remote-install.iso | tail -1)}
mkdir -p "$D"
mon() { python3 -I - "$D/monitor" "$@" <<'PY'
import socket, sys, time
s = socket.socket(socket.AF_UNIX); s.connect(sys.argv[1]); time.sleep(0.2); s.recv(65536)
for c in sys.argv[2:]:
    s.sendall((c + "\n").encode()); time.sleep(0.15)
time.sleep(0.8)
PY
}
case ${1:-} in
  start|boot)
    if [[ -f $D/pid ]] && kill -0 "$(cat "$D/pid")" 2>/dev/null; then echo 'already running' >&2; exit 1; fi
    [[ $1 == boot && -f $D/vars.fd ]] || cp "$OVMF/OVMF_VARS.secboot.fd" "$D/vars.fd"
    [[ -f $D/nvme.qcow2 ]] || qemu-img create -q -f qcow2 "$D/nvme.qcow2" 1000G
    disks=(-drive "if=none,id=nvm,format=qcow2,file=$D/nvme.qcow2,discard=unmap" -device nvme,drive=nvm,serial=TESTNVME1000)
    if [[ $1 == start ]]; then
      disks+=(-drive "if=none,id=stick,format=raw,file=$ISO,snapshot=on" -device usb-storage,bus=xhci.0,drive=stick,removable=on,serial=STICK)
      if [[ -n ${OTHER_USB:-} ]]; then
        qemu-img create -q -f qcow2 "$D/other.qcow2" 2000G
        disks+=(-drive "if=none,id=oth,format=qcow2,file=$D/other.qcow2" -device usb-storage,bus=xhci.0,drive=oth,serial=OTHERUSB)
      fi
    fi
    qemu-system-x86_64 -name remote-install-test -machine q35,smm=on,accel=kvm -cpu host -m "${MEM:-5120}" -smp 4 \
      -global driver=cfi.pflash01,property=secure,value=on \
      -drive "if=pflash,format=raw,readonly=on,file=$OVMF/OVMF_CODE.secboot.fd" \
      -drive "if=pflash,format=raw,file=$D/vars.fd" -device qemu-xhci,id=xhci "${disks[@]}" \
      -nic user,model=virtio-net-pci,hostfwd=tcp:127.0.0.1:2224-:22 -device virtio-vga -display none \
      -monitor "unix:$D/monitor,server,nowait" -serial "file:$D/serial.log" -daemonize -pidfile "$D/pid"
    echo started ;;
  type)
    keys=()
    for ((i = 0; i < ${#2}; i++)); do c=${2:i:1}; [[ $c == - ]] && c=minus; keys+=("sendkey $c"); done
    mon "${keys[@]}" "sendkey ret" ;;
  shot) mon "screendump $(realpath "$2") -f png" ;;
  stop) kill "$(cat "$D/pid")" 2>/dev/null && echo stopped; rm -f "$D/pid" ;;
  *) sed -n '2,10p' "$0"; exit 2 ;;
esac
