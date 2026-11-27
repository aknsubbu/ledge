#!/usr/bin/env python3
"""Fake TUI for testing ptydriver: prints a menu, redraws with cursor moves, reads single keys."""
import sys, termios, tty, time
fd = sys.stdin.fileno(); old = termios.tcgetattr(fd); tty.setcbreak(fd)
try:
    sys.stdout.write("\x1b[1mFake menu\x1b[0m\r\nDo you want to proceed?\r\n 1. Yes\r\n 2. No\r\n"); sys.stdout.flush()
    while True:
        k = sys.stdin.read(1)
        if k == "1":
            # redraw in place: up 4 lines, erase to end, print result
            sys.stdout.write("\x1b[4A\x1b[J\x1b[32mANSWERED-YES\x1b[0m\r\nType something:\r\n"); sys.stdout.flush()
        elif k == "q": break
        elif k in ("\r", "\n"):
            sys.stdout.write("\r\nGOT-ENTER\r\n"); sys.stdout.flush()
        else:
            sys.stdout.write(k); sys.stdout.flush()
finally:
    termios.tcsetattr(fd, termios.TCSADRAIN, old)
