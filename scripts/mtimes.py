#!/usr/bin/env python3
import hashlib
import json
import os
import subprocess
import sys
import time


def entries(root, rel=""):
    with os.scandir(os.path.join(root, rel)) as it:
        for entry in it:
            path = os.path.join(rel, entry.name)
            if entry.is_symlink() or entry.is_file(follow_symlinks=False):
                yield path
            elif entry.is_dir(follow_symlinks=False) and path != ".git":
                yield from entries(root, path)


def digest(root, rel):
    path = os.path.join(root, rel)
    if os.path.islink(path):
        return "link:" + os.readlink(path)
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def git(root, *args):
    out = subprocess.run(["git", "-C", root, *args], capture_output=True, check=True).stdout
    return out.decode(errors="surrogateescape").split("\0")[:-1]


def tracked(root):
    blobs, pins, attrs = {}, {}, []
    for entry in git(root, "ls-files", "-s", "-z"):
        meta, path = entry.split("\t", 1)
        mode, sha, _stage = meta.split(" ")
        if mode == "160000":
            pins[path + "/"] = "pin:" + sha
        else:
            blobs[path] = f"git:{mode}:{sha}"
            if os.path.basename(path) == ".gitattributes":
                attrs.append(sha)
    salt = ":".join(attrs)
    blobs = {path: f"{d}:{salt}" for path, d in blobs.items()}
    for path in git(root, "diff-files", "--name-only", "-z"):
        blobs.pop(path, None)
    return blobs, pins


def pinned(pins, rel):
    at = rel.find("/")
    while at != -1:
        pin = pins.get(rel[: at + 1])
        if pin:
            return pin
        at = rel.find("/", at + 1)
    return None


def main(root, manifest):
    now = time.time_ns()
    with open(manifest, encoding="utf-8") as f:
        text = f.read()
    before = json.loads(text) if text else {}
    blobs, pins = tracked(root)
    after = {}
    kept = 0
    for rel in entries(root):
        sha = blobs.get(rel) or pinned(pins, rel) or digest(root, rel)
        old = before.get(rel)
        if old and old[0] == sha:
            stamp = old[1]
            kept += 1
        else:
            stamp = now
        os.utime(os.path.join(root, rel), ns=(stamp, stamp), follow_symlinks=False)
        after[rel] = [sha, stamp]
    with open(manifest, "w", encoding="utf-8") as f:
        json.dump(after, f)
    print(f"mtimes: {kept} of {len(after)} files unchanged since the last build")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
