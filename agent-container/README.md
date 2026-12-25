# agent-container

Runs coding agents in their own system container on a Fedora machine you also
use yourself. The container has its own systemd, home folder, packages and
firewall rules, and runs at close to native speed because it shares the kernel.

It suits a laptop used for both work and agents, a desktop with an agent
corner, or a home server. Nothing here depends on which agents you run.

## What agents can and cannot reach

| | |
| --- | --- |
| Internet | yes |
| Your files, browser, desktop session | no, unless you share them |
| This machine's network services | no (DHCP and DNS only) |
| Private networks (LAN, tailnet addresses) | no |
| RAM | up to `MEMORY` |
| CPU | all of it, but the desktop wins when busy |

The container shares the host's kernel, so a kernel exploit could escape it.
Use a virtual machine for code you believe is hostile. `KVM` and `GPU` each
expose one more kernel interface. If you run Tailscale inside the container,
agents can reach whatever your tailnet policy allows that node.

## Set up

1. Install Fedora with **Encrypt my data** ticked. The container lives on the
   same disk, so it is encrypted too. Encryption protects a powered-off machine.
2. Configure and create the container:

   ```bash
   cp container.env.example container.env   # then edit
   ./host-setup.sh --dry-run
   ./host-setup.sh
   ./check-isolation.sh agents 192.168.1.1:80   # an address on your LAN
   ```

3. Open a shell with `sudo incus exec agents -- su - "$USER"`, or
   `ssh <container address>` (`sudo incus list` shows it). Web apps in the
   container open in the host's browser at that address when they listen on
   `0.0.0.0`.

## Move an existing agent machine in

```bash
# old machine: choose what to leave behind, then check the total
cp excludes.example excludes
./copy-home.sh --size user@new-host 2222 excludes
# new machine
./migration-port.sh agents open
# old machine: copy while still working, then stop everything and copy again
./copy-home.sh user@new-host 2222 excludes
# new machine
./migration-port.sh agents close
```

`SSH_KEY` in `container.env` must be the old machine's public key for the copy.
Private keys and credential files are copied unless you exclude them. Use the
same username so absolute paths stay valid. Reflinked copies become full
copies, so the result can be larger than the old disk usage. Packages and files
outside the home folder are not copied. Stop agents and services on the old
machine before starting them in the container.

## Tested

On a Fedora 45 virtual machine with SELinux enforcing: setup from scratch and
rerun, `check-isolation.sh`, rootless Podman, user services, the memory cap, the
copy, and a host reboot. A full-size home and a graphical agent app have not
been tested.

## Adapt it

- **Another use:** change `NAME`, `MEMORY` and `excludes`.
- **More packages:** add them to `container-setup.sh`.
- **Another host distro:** replace the `dnf` line in `host-setup.sh`. The rest
  needs Incus, firewalld and systemd.

## Remove it

This deletes everything inside the container:

```bash
sudo incus delete --force agents
sudo incus network delete agentbr0
sudo incus storage delete agents
sudo firewall-cmd --permanent --delete-policy=agents-out
sudo firewall-cmd --permanent --delete-zone=agents
sudo firewall-cmd --reload
```
