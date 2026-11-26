#!/usr/bin/env python3
"""Fake UDS peers for S5. usage: fakes.py stale|silent|noaccept <path>
 stale    : bind a socket file then exit WITHOUT unlinking (file exists, nobody listening)
 silent   : listen+accept, read the request, never reply (runs until killed)
 noaccept : listen(0) but never call accept() (runs until killed)"""
import os, socket, sys, time
mode, path = sys.argv[1], sys.argv[2]
try: os.unlink(path)
except FileNotFoundError: pass
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.bind(path)
if mode == "stale":
    s.close(); sys.exit(0)           # leaves the inode behind
s.listen(0 if mode == "noaccept" else 128)
print("ready", flush=True)
if mode == "noaccept":
    time.sleep(10**6)
conns = []
while True:
    c, _ = s.accept(); conns.append(c)   # keep refs: never reply, never close
    try: c.settimeout(0.01); c.recv(65536)
    except Exception: pass
