# Task for the agent: install Fedora from this live USB

You run on another machine and reach this live system over SSH as `liveuser`, which has
passwordless sudo. You install Fedora Workstation on the internal disk. **Everything on that
disk is erased.**

## What the person does

1. Boots the stick, connects the network and unplugs every other USB disk.
2. Confirms the disk to erase, after you name its model, size and serial.
3. Types the disk encryption passphrase and the login password in the boxes on the new
   machine's screen. Never ask for either in chat.
4. Removes the stick when told, then types the passphrase at boot.

## Hard rules

- Write only to the disk that `install-fedora --check` selects, and pass its serial. Never pick
  a disk by a name such as `/dev/sda`.
- Never write to a USB or external disk, and never undo the read-only rule on them.
- If `--check` refuses, fix the cause it names. Do not partition by hand unless the person
  agrees after seeing `lsblk -o NAME,SIZE,TRAN,MODEL,SERIAL`.
- Never print, copy or send private keys, the passphrase or the password.

## Steps

1. `cat /proc/cmdline; nmcli general status`, and check any hardware the person cares about while
   nothing is installed yet: Wi-Fi, sound, touch, sleep.
2. `sudo install-fedora --check`. Show the person the disk and what is on
   it. Wait for a clear yes to erasing it.
3. Install in the background, so a dropped connection cannot stop it:
   `sudo systemd-run --unit=remote-install /usr/local/bin/install-fedora --install --expect-serial 'SERIAL'`
   Follow it with `sudo tail -f /var/log/remote-install.log`. Tell the person when the boxes
   appear. It ends with a list of checks and `INSTALL OK`.
4. `sudo systemctl reboot`. The person removes the stick and types the passphrase.
5. Connect to the installed system as the new user. It has a new host key: read it on the new
   machine with `ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub`, or accept it once on a
   network you trust. Check `systemctl --failed` and `lsblk -f` (the root must be on `crypto_LUKS`).
6. Continue with the machine's setup.
7. When everything is done, remove your access: `/etc/sudoers.d/90-setup`, your key in
   `~/.ssh/authorized_keys`, `sshd` unless the person wants it, `/etc/remote-install`, and the
   tunnel if there is one: `remote-install-tunnel.service`, `/usr/local/bin/remote-install-tunnel`
   and its key on the server.

If the installer stops half way, fix the cause and run it again. It starts from the beginning.
