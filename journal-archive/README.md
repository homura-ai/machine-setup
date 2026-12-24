# Journal archive

The systemd journal drops old entries once it is full. `journal-archive` keeps
what your own user services printed: the output of every service whose unit
file is in `~/.config/systemd/user`, plus systemd's warnings and errors about
them. It writes one `YYYY-MM-DD.jsonl.gz` per finished day to
`~/.local/state/journal-archive/`, readable only by you. The first run archives
every finished day the journal still has.

```bash
zcat ~/.local/state/journal-archive/2026-12-2*.jsonl.gz | jq -r 'select(.unit == "wt-reap.service") | "\(.at) \(.message)"'
```

It copies messages as printed, so a service that prints a secret has it here too.
Leave a service out with `--exclude NAME.service` in the unit's `ExecStart`.

## Install

Requires Python 3.9+ and systemd 254 or later.

```bash
install -Dm755 journal-archive/journal-archive ~/.local/bin/journal-archive
install -Dm644 journal-archive/journal-archive.service ~/.config/systemd/user/journal-archive.service
install -Dm644 journal-archive/journal-archive.timer ~/.config/systemd/user/journal-archive.timer
systemctl --user daemon-reload
systemctl --user enable --now journal-archive.timer
```

To stop it, run `systemctl --user disable --now journal-archive.timer`.
Run its tests with `python3 -m unittest test_journal_archive` in this folder.
