#!/usr/bin/env python3
"""Lightweight debounced inotify watcher for local git repositories.

Watches discovered repository roots/worktrees (skipping .git/objects, node_modules,
venv, target, build, dist) and prints a single JSON event line whenever files change,
debounced by 350ms so bursts collapse into one refresh.
"""
import ctypes
import ctypes.util
import json
import os
import select
import struct
import sys
import time

IN_CLOSE_WRITE = 0x00000008
IN_MOVED_FROM = 0x00000040
IN_MOVED_TO = 0x00000080
IN_CREATE = 0x00000100
IN_DELETE = 0x00000200
IN_MODIFY = 0x00000002
IN_MASK = IN_CLOSE_WRITE | IN_MOVED_FROM | IN_MOVED_TO | IN_CREATE | IN_DELETE | IN_MODIFY
IN_NONBLOCK = 0o0004000
IN_CLOEXEC = 0o2000000

SKIP_NAMES = {"node_modules", "venv", ".venv", "__pycache__", "target", "build", "dist", "objects", "logs"}
MAX_WATCHES = 4096
DEBOUNCE_SEC = 0.35


def load_libc():
    name = ctypes.util.find_library("c") or "libc.so.6"
    libc = ctypes.CDLL(name, use_errno=True)
    libc.inotify_init1.argtypes = [ctypes.c_int]
    libc.inotify_init1.restype = ctypes.c_int
    libc.inotify_add_watch.argtypes = [ctypes.c_int, ctypes.c_char_p, ctypes.c_uint32]
    libc.inotify_add_watch.restype = ctypes.c_int
    return libc


def collect_dirs(paths):
    dirs = []
    seen = set()
    for p in paths:
        if len(dirs) >= MAX_WATCHES:
            break
        if not os.path.isdir(p):
            continue
        for root, subdirs, _ in os.walk(p, followlinks=False):
            subdirs[:] = [d for d in subdirs if d not in SKIP_NAMES and not (d.startswith(".") and d != ".git")]
            if root not in seen:
                seen.add(root)
                dirs.append(root)
                if len(dirs) >= MAX_WATCHES:
                    break
    return dirs


def main(argv):
    paths = [os.path.abspath(os.path.expanduser(a)) for a in argv if a.strip()]
    if not paths:
        return 0
    try:
        libc = load_libc()
        fd = libc.inotify_init1(IN_NONBLOCK | IN_CLOEXEC)
        if fd < 0:
            print(json.dumps({"event": "error", "detail": "inotify unavailable"}), flush=True)
            return 1
    except Exception as e:
        print(json.dumps({"event": "error", "detail": str(e)}), flush=True)
        return 1

    watched = 0
    for d in collect_dirs(paths):
        wd = libc.inotify_add_watch(fd, d.encode("utf-8", errors="ignore"), IN_MASK)
        if wd >= 0:
            watched += 1
    print(json.dumps({"event": "ready", "watches": watched}), flush=True)

    pending_at = None
    event_hdr = struct.Struct("iIII")
    try:
        while True:
            timeout = 0.1 if pending_at is not None else 2.0
            r, _, _ = select.select([fd], [], [], timeout)
            if r:
                try:
                    buf = os.read(fd, 65536)
                except BlockingIOError:
                    buf = b""
                if buf:
                    pos = 0
                    relevant = False
                    while pos + event_hdr.size <= len(buf):
                        _, _, _, name_len = event_hdr.unpack_from(buf, pos)
                        pos += event_hdr.size
                        raw_name = buf[pos : pos + name_len].rstrip(b"\x00").decode("utf-8", errors="ignore")
                        pos += name_len
                        if not raw_name.endswith(".lock"):
                            relevant = True
                    if relevant:
                        pending_at = time.monotonic()
            if pending_at is not None and (time.monotonic() - pending_at) >= DEBOUNCE_SEC:
                pending_at = None
                print(json.dumps({"event": "changed"}), flush=True)
    except KeyboardInterrupt:
        return 0
    finally:
        os.close(fd)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
