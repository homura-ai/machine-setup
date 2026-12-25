#!/usr/bin/env python3
"""Build a tar layer for `mkfs.erofs --incremental=data --tar=f`, without root.

Walks a staging directory (files laid out at their target paths) and writes a
PAX tar where every entry is owned by root (or as overridden), keeps the staged
mode, and carries an explicit security.selinux label computed from the BASE
image's file_contexts. Parent directories that are symlinks in the base image
(e.g. /lib -> usr/lib, /usr/sbin -> bin) are resolved so the layer never
replaces a base symlink with a directory. Directories that already exist in
the base get no entry, so their metadata is untouched.

usage: mklayer.py --stage DIR --base-root MNT --out layer.tar [--meta FILE]
  --meta: lines "path mode uid gid" overriding staged metadata (octal mode).
"""
import argparse
import os
import stat
import subprocess
import sys
import tarfile


def resolve_parent(base_root, path):
    """Resolve symlinks in the parent components of absolute `path` against
    the base image mounted at base_root. The final component is kept."""
    parts = [p for p in path.split("/") if p]
    cur = "/"
    for i, comp in enumerate(parts[:-1]):
        nxt = os.path.join(cur, comp)
        for _ in range(40):
            host = base_root + nxt
            if os.path.islink(host):
                tgt = os.readlink(host)
                nxt = os.path.normpath(tgt if tgt.startswith("/") else os.path.join(os.path.dirname(nxt), tgt))
            else:
                break
        cur = nxt
    return os.path.join(cur, parts[-1]) if parts else "/"


def label_for(fc, path, mode):
    kind = {stat.S_IFDIR: "dir", stat.S_IFLNK: "lnk_file", stat.S_IFREG: "file"}[stat.S_IFMT(mode)]
    out = subprocess.run(["matchpathcon", "-f", fc, "-n", "-m", kind, path],
                         capture_output=True, text=True)
    lbl = out.stdout.strip()
    if out.returncode != 0 or not lbl or ":" not in lbl:
        sys.exit(f"mklayer: no SELinux label for {path}: {out.stderr.strip()}")
    return lbl


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--stage", required=True)
    ap.add_argument("--base-root", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--meta")
    ap.add_argument("--fc", help="file_contexts (default: base image's targeted policy)")
    a = ap.parse_args()

    fc = a.fc or os.path.join(a.base_root, "etc/selinux/targeted/contexts/files/file_contexts")
    if not os.path.isfile(fc):
        sys.exit(f"mklayer: file_contexts not found: {fc}")
    meta = {}
    if a.meta:
        for line in open(a.meta):
            line = line.split("#", 1)[0].split()
            if line:
                meta[line[0]] = (int(line[1], 8), int(line[2]), int(line[3]))

    entries = []
    for dirpath, dirnames, filenames in os.walk(a.stage):
        dirnames.sort()
        for name in sorted(dirnames) + sorted(filenames):
            host = os.path.join(dirpath, name)
            rel = "/" + os.path.relpath(host, a.stage)
            entries.append((rel, host))

    seen = set()
    emitted_dirs = set()

    def emit_base_ancestors(tar, target):
        """mkfs.erofs --incremental rewrites every ancestor directory of a tar entry and,
        without an explicit entry, gives it the builder's uid and mode 0777. So emit each
        ancestor that exists in the base with the base's own owner/mode/mtime and the
        policy label (kiwi labels the whole tree from file_contexts too)."""
        anc = []
        p = os.path.dirname(target)
        while True:
            anc.append(p)
            if p == "/":
                break
            p = os.path.dirname(p)
        for d in reversed(anc):
            if d in emitted_dirs or not os.path.isdir(a.base_root + d) or os.path.islink(a.base_root + d):
                continue
            emitted_dirs.add(d)
            st = os.lstat(a.base_root + d)
            ti = tarfile.TarInfo("." if d == "/" else d.lstrip("/"))
            ti.type = tarfile.DIRTYPE
            ti.mode, ti.uid, ti.gid, ti.mtime = stat.S_IMODE(st.st_mode), st.st_uid, st.st_gid, int(st.st_mtime)
            ti.uname = ti.gname = "root" if st.st_uid == 0 else ""
            lbl = label_for(fc, d, st.st_mode)
            ti.pax_headers = {"SCHILY.xattr.security.selinux": lbl + "\0"}
            tar.addfile(ti)
            print(f"{oct(ti.mode)[2:]:>5} {ti.uid}:{ti.gid} {lbl:40} {d}  (base dir, metadata kept)")

    with tarfile.open(a.out, "w", format=tarfile.PAX_FORMAT) as tar:
        for rel, host in entries:
            st = os.lstat(host)
            target = resolve_parent(a.base_root, rel)
            if target in seen:
                sys.exit(f"mklayer: duplicate target {target} (from {rel})")
            seen.add(target)
            in_base = os.path.lexists(a.base_root + target)
            if stat.S_ISDIR(st.st_mode):
                if in_base:
                    # an existing dir, or a symlink to a dir (e.g. /lib -> usr/lib): children are
                    # resolved through it by resolve_parent(); leave the base entry untouched
                    if not os.path.isdir(a.base_root + resolve_parent(a.base_root, target + "/x")[:-2]):
                        sys.exit(f"mklayer: {target} is a dir in stage but not in base")
                    seen.discard(target)
                    continue
            elif in_base and os.path.isdir(a.base_root + target) and not os.path.islink(a.base_root + target):
                sys.exit(f"mklayer: refusing to replace base directory {target}")
            emit_base_ancestors(tar, target)
            if stat.S_ISDIR(st.st_mode):
                emitted_dirs.add(target)
            ti = tarfile.TarInfo(target.lstrip("/"))
            mode, uid, gid = stat.S_IMODE(st.st_mode), 0, 0
            if rel in meta:
                mode, uid, gid = meta[rel]
            ti.mode, ti.uid, ti.gid = mode, uid, gid
            ti.uname = ti.gname = "root" if uid == 0 else ""
            ti.mtime = int(st.st_mtime)
            if stat.S_ISDIR(st.st_mode):
                ti.type = tarfile.DIRTYPE
            elif stat.S_ISLNK(st.st_mode):
                ti.type = tarfile.SYMTYPE
                ti.linkname = os.readlink(host)
            elif stat.S_ISREG(st.st_mode):
                ti.type = tarfile.REGTYPE
                ti.size = st.st_size
            else:
                sys.exit(f"mklayer: unsupported file type {rel}")
            lbl = label_for(fc, target, st.st_mode)
            ti.pax_headers = {"SCHILY.xattr.security.selinux": lbl + "\0"}
            if ti.type == tarfile.REGTYPE:
                with open(host, "rb") as f:
                    tar.addfile(ti, f)
            else:
                tar.addfile(ti)
            print(f"{oct(mode)[2:]:>5} {uid}:{gid} {lbl:40} /{ti.name}" + (f" -> {ti.linkname}" if ti.linkname else ""))


if __name__ == "__main__":
    main()
