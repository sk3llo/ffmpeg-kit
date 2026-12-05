#!/usr/bin/env python3
"""load_test.py <libffmpegkit.so>: loads the bundle's C API and runs sessions through it.

Checks that the library and everything it needs load on this machine, that an FFmpeg session
runs, and that a session created before 10 newer ones still runs and can be released (#188).
"""
import ctypes
import json
import sys

lib = ctypes.CDLL(sys.argv[1])
lib.ffmpegkit_create_ffmpeg_session.restype = ctypes.c_void_p
lib.ffmpegkit_get_session_json.restype = ctypes.c_void_p


def create(args):
    arr = (ctypes.c_char_p * len(args))(*[a.encode() for a in args])
    return json.loads(ctypes.string_at(lib.ffmpegkit_create_ffmpeg_session(arr, len(args))))["sessionId"]


def run(sid):
    lib.ffmpegkit_ffmpeg_execute(ctypes.c_long(sid))
    return lib.ffmpegkit_session_get_return_code(ctypes.c_long(sid))


ENCODE = ["-hide_banner", "-f", "lavfi", "-i", "testsrc=d=1:s=160x120", "-f", "null", "-"]
failed = False

rc = run(create(ENCODE))
print(f"session runs: rc={rc}")
failed |= rc != 0

first = create(ENCODE)
for _ in range(10):
    create(["-version"])
rc = run(first)
print(f"session created before 10 newer ones runs: rc={rc}")
failed |= rc != 0

lib.ffmpegkit_release_session(ctypes.c_long(first))
found = lib.ffmpegkit_get_session_json(ctypes.c_long(first))
print(f"released session found: {bool(found)}")
failed |= bool(found)

sys.exit(1 if failed else 0)
