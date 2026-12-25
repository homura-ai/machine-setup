# remote-install

A Fedora Workstation live USB that lets an agent on another machine do the install.
You boot the stick, connect it to the network, confirm the disk to erase and type two
passwords on the new machine. The agent does the rest over SSH.

The agent stays on the machine where it is already signed in, so the stick holds no agent
login. The installed system is encrypted, except for `/boot`.

## Build the stick

Needs a Fedora machine, about 12 GB free and no root.

```bash
cp install.env.example install.env     # then edit
./build.sh
```

It checks Fedora's signature on the official ISO, adds the files in `overlay/`, and leaves the
signed boot files alone, so Secure Boot keeps working. At the end it prints how to pin the
live system's host key and how to connect.

If the machines are not on the same network, set `TUNNEL` to a server both can reach. The live
system then opens a reverse SSH tunnel there. `build.sh` prints the line that limits its key to that.

Write `/var/tmp/remote-install/Fedora-*-remote-install.iso` to a USB stick with Fedora Media
Writer. **That erases the stick.** Treat it as private: it holds the live system's host key and,
with `TUNNEL`, the tunnel key.

## Install

Boot the stick on the new machine and tell the agent to follow
[TASK.md](overlay/etc/remote-install/TASK.md). `install-fedora`:

- accepts only one internal disk, within the size range you set, whose serial matches;
- refuses to run while any other disk is attached, and USB disks are read-only;
- asks for the encryption passphrase and login password on the new machine's own screen;
- copies the live system to encrypted btrfs, sets up booting, and checks the result;
- copies the Wi-Fi settings, turns on `sshd` with your key, and adds the temporary
  `/etc/sudoers.d/90-setup`, which the agent removes at the end.

The agent has full control of the live system, so it could read what you type there. The rules
tell it not to.

## Test

```bash
./test-vm.sh start                      # boot the stick in a virtual machine
ssh -p 2224 liveuser@127.0.0.1          # install as in TASK.md, serial TESTNVME1000
./test-vm.sh stop
./test-vm.sh boot                       # boot the installed disk
./test-vm.sh type my-passphrase
```

Tested this way on Fedora 45, with Secure Boot: installing over existing Windows and Linux
partitions, the password boxes, refusing a wrong serial or a USB disk plugged in at any point
before erasing, and starting the encrypted system. Not tested: this version on a real laptop,
Wi-Fi, SATA disks and `TUNNEL`.

## Files

- `build.sh`, `mklayer.py`: build the ISO.
- `overlay/`: files added to the live system.
- `overlay/usr/local/bin/install-fedora`: the installer.
- `overlay/etc/remote-install/TASK.md`: the agent's task.
- `test-vm.sh`: tries the ISO in a virtual machine.
