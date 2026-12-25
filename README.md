# machine-setup

Tools for moving an agent workstation (Claude Code, Codex, T3 Code, CLIProxyAPI
and one project repo) to a fresh Fedora machine, and for stopping or containing
agents on it. Each piece stands alone.

These are not tied to one person's setup. Settings live in `.env` files and
exclude lists, so you can use one tool by itself, or adapt the set to a laptop,
desktop or server. Keep your own `.env` and `excludes` files out of Git.

## Let an agent do it

Give this repo to a coding agent instead of running the scripts yourself. The
agent looks at your actual machines, adapts the steps and fixes what breaks. The
scripts cover the parts that should work the same way every time.

1. Install the OS on the new machine, preferably
   [with an installer the agent builds](#automate-the-os-install), which also
   does step 2. By hand, tick disk encryption and use the same username as on the
   old machine.
2. Let the old machine in for the setup. On the new machine:

   ```bash
   sudo systemctl enable --now sshd
   echo "$USER ALL=(ALL) NOPASSWD: ALL" | sudo tee /etc/sudoers.d/90-setup
   ```

   On the old machine, `ssh-copy-id NEW_HOST` and enter your password once.
3. On the old machine, tell an agent about your setup, for example:

   > Set up NEW_HOST from this machine using
   > https://github.com/homura-ai/machine-setup. Follow "Rules for the agent" in
   > the README. I also use NEW_HOST myself, so keep agents in a container. They
   > must not get my browser, games or chat apps. Leave out anything that can be
   > downloaded again.

Until step 7 below is done, agents on the old machine fully control the new one.
Do not put personal data on it before then.

### Automate the OS install

Ask the agent on the old machine to make a USB installer that answers the
installer's questions. You then boot it, confirm the disk to erase and type the
encryption passphrase.

- **Debian, for a machine only agents use:**
  [agent-box-iso](https://github.com/homura-ai/agent-box-iso) builds one. It does
  not encrypt the disk.
- **Fedora:** the agent writes a kickstart file and adds it to the Fedora
  Everything network-install ISO with `mkksiso` (package `lorax`). The
  Workstation live ISO does not take a kickstart file. This route has not been
  tested yet.

What the agent must put in the Fedora kickstart file:

- Encrypted btrfs, with no passphrase in the file, so the installer asks for it.
- No preselected disk and no automatic erase. The person picks the disk.
- The same username, hostname, time zone and keyboard as agreed, and the
  Workstation packages.
- In `%post`: turn on `sshd`, authorize the old machine's public key, and add
  `/etc/sudoers.d/90-setup`. Step 7 of the rules removes these again.
- No plain-text passwords, Wi-Fi keys or private keys. Use a password hash, and
  treat the USB stick as private.

The agent tests the installer in a virtual machine with an empty disk first. It
asks before writing the USB stick, naming the exact device, because that erases
the stick.

### Rules for the agent

1. Look before changing anything: OS, disk, memory, encryption, services and the
   size of what would be copied. Say so early if it will not fit.
2. Pick the path. If the person also uses the new machine, use
   [`agent-container/`](agent-container/README.md). If it is only for agents, use
   `setup-new-machine.sh`. Read a script and its dry run before running it.
3. Agree on what agents must not see, then search the copy list for it. Browser
   profiles, keyrings and game folders can sit in several places.
4. With a container, run `check-isolation.sh` with a real LAN address. Copy
   nothing until it passes.
5. Copy while the old machine keeps working. Handle what a file copy misses:
   packages, system services, Podman volumes, and databases in use. Test the
   agent apps on the new machine without starting a login that is still active
   on the old one.
6. Ask before stopping anything on the old machine, switching over, deleting
   data or spending money. The person does all sign-ins. Then stop everything on
   the old machine, make the final copy and start the new one.
7. Remove your own access: close the copy port, and on the new machine delete
   your key from `~/.ssh/authorized_keys` and `/etc/sudoers.d/90-setup`, and turn
   `sshd` off unless the person wants it. Check from the old machine that login
   now fails.
8. Keep the old machine intact until the person confirms the new one works.
   Report what was tested, what was not, and how to undo each choice.

Keep personal settings and copy lists out of this public repo. Send back fixes
that would help other setups.

## Tools

| Tool | What it does |
| --- | --- |
| `setup-new-machine.sh` | Prepares a Fedora workstation from an existing one over SSH. |
| `agent-container/` | Isolates agents in a system container on a machine you also use yourself, and moves an existing agent home into it. |
| `killall/` | Points to the standalone agents-killall tool and documents its config. |
| `spawn-cap/` | Limits concurrent agent runs per thread subtree through a Claude Code or Codex hook. |
| `t3-load-build/` | Loads a staged T3 Code build and rolls back if startup or a configured wake message fails. |
| `worktrees/` | Creates reflinked Git worktrees and reaps stale clean checkouts. |
| `journal-archive/` | Keeps the output of your own user services after the journal rotates. |
| `gnome/` | Example GNOME preferences in dconf format. |

## Move to a new machine by script

Run `setup-new-machine.sh` on the old machine. It checks the new machine's
user and Fedora version and verifies that agents and proxies are stopped.
It installs OS packages, copies the agent binaries, writes new proxy keys and
CLI configs, and verifies binary checksums without running the binaries. It
copies one project repo, including nested repos and Git history.
`rsync-excludes` keeps out credentials, `.env` files, keys, auth stores and `.git/config`.
`verify-repo.py` compares every Git HEAD and checks the status of the main
repo and selected nested repos. The script leaves both proxy units disabled
and prints `SWITCH-CHECKLIST.txt` for the manual switch.

Copy `machine.env.example` to `machine.env`. Set the destination host and
user, SSH identity, Fedora version, installed tool versions and project repo.
Assignments in the sourced env file override environment variables.
`--host` overrides both. Set `VERIFY_EXACT_STATUS` to the colon-separated
names of top-level nested repos whose Git status must also match exactly.

```bash
bash setup-new-machine.sh --dry-run
bash setup-new-machine.sh
bash setup-new-machine.sh --host new-laptop --env other.env
```

Read the dry run before running the migration. Establish SSH host-key trust
with the destination first. Reruns keep existing keys and back up replaced
files under `~/.local/state/laptop-setup/backups/` on the new machine. To undo
the migration, restore those backups and remove files created by the setup.

## Route existing clients through another machine

On the client machine, configure both clients for the loopback proxies and
free local ports 8317 and 8318. Then run:

```bash
PROXY_HOST=proxy.example.net PROXY_SSH_USER=your-user ./route-via-proxy.sh
```

`PROXY_SSH_USER` defaults to your local username. The script reads both
client keys over SSH and updates the tokens in `~/.claude/settings.json` and
`~/.codex/config.toml`. It runs an SSH tunnel in the foreground so the
clients can reach the remote proxies through their existing loopback URLs.
Keep it running while you use the proxies. Stop the tunnel and copy each
`.bak` file back to restore the prior configuration. A rerun overwrites
those backups.

## Tests

The migration has been checked with dry runs and offline tests. A full
migration from these scripts has yet to be verified.

```bash
python3 -m unittest test_setup                                   # 6: dry run runs no tools, configure.py, rsync excludes, verify-repo
(cd t3-load-build && python3 -m unittest test_load)               # 9
(cd spawn-cap && python3 -m unittest test_spawn_cap)              # 22
(cd journal-archive && python3 -m unittest test_journal_archive)  # 2
bash setup-new-machine.sh --dry-run --host example.invalid       # prints every command, runs none
```

## Dependencies

bash, Python 3.10+, ssh, rsync, git and sha256sum on the old machine. The new
machine needs Fedora (the dnf package list), x86_64 and passwordless `sudo -n`
for the package step.

See each helper's README for install and uninstall instructions.

## Limits

- The migration copies one repo and the specific agent stack named above. It
  never copies OAuth or auth files, so every account must be signed in again
  by hand (`SWITCH-CHECKLIST.txt`).
- It is Fedora- and x86_64-only, and assumes the Linux home layout used here
  (`~/.local/share/claude/versions`, `~/.codex/packages/standalone`, `~/app`).
