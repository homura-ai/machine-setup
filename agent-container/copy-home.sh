#!/usr/bin/env bash
# Copy a home folder into the container. Run on the OLD machine; rerun to catch up.
#   copy-home.sh [--size | --dry-run | --final | --final-dry-run] USER@NEW_HOST PORT EXCLUDE_FILE
# --size prints the total without connecting. --final also DELETES files in the
# container's home that are gone from this one (excluded paths are kept), so use it
# once everything is stopped here and before the container is in use.
set -euo pipefail
mode=copy
case ${1:-} in --size|--dry-run|--final|--final-dry-run) mode=${1#--}; shift ;; esac
dest=${1:?USER@NEW_HOST} port=${2:?PORT} exclude=${3:?EXCLUDE_FILE}
[[ -f $exclude ]] || { echo "No such file: $exclude" >&2; exit 2; }
opts=(-aH --numeric-ids --one-file-system --partial "--exclude-from=$exclude")
if [[ $mode == size ]]; then
    empty=$(mktemp -d); trap 'rmdir "$empty"' EXIT
    rsync "${opts[@]}" --dry-run --stats "$HOME/" "$empty/" | grep -E '^(Number of files|Total file size)'
    exit
fi
[[ $mode != final* ]] || opts+=(--delete-delay)
[[ $mode != *dry-run ]] || opts+=(--dry-run --itemize-changes)
rc=0
rsync "${opts[@]}" --info=progress2 -e "ssh -p $port" "$HOME/" "$dest:./" || rc=$?
# 24: files vanished mid-copy, normal while the old machine is still in use.
((rc == 24)) && { echo 'Some files changed during the copy; rerun once everything is stopped.'; rc=0; }
exit $rc
