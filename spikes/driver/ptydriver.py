#!/usr/bin/env python3
"""ptydriver: drive an interactive TUI (claude) in a pseudo-terminal, acting as the human.

Stdlib only (pty/os/select/termios/fcntl/socket). `pyte` is not installed and we do not install anything,
so a minimal terminal emulator (cursor movement, erase, scroll; SGR/modes ignored) keeps an approximate
current-screen grid, plus a rolling ANSI-stripped stream buffer.

Two modes:
  ptydriver.py serve [--cwd DIR] [--rows N --cols N] [--sock PATH] [--clean-env] -- CMD ARGS...
      spawn CMD in a pty and listen on a unix socket for control commands.
  ptydriver.py ctl <op> [args]      (client; prints the reply)
      scenario NAME           switch transcript log to out/NAME.log
      send TEXT               type TEXT then Enter (Enter sent as \\r after a short pause)
      type TEXT               type TEXT, no Enter
      key K                   single key: a literal char, or enter|esc|up|down|tab|ctrl-c|ctrl-d
      wait REGEX [TIMEOUT]    wait until REGEX matches the screen (or recent stream); prints MATCH/TIMEOUT + elapsed
      screen                  print current screen text
      mark                    remember stream position (for `wait --since-mark` / `since`)
      since                   print stream text since last mark
      alive                   print alive|dead and exit status
      quit                    kill child and stop server
Every chunk of output is logged (timestamped, ANSI-stripped); screen row changes are logged at <=1 Hz.
"""
import fcntl, json, os, pty, re, select, signal, socket, struct, sys, termios, threading, time

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "out")
DEFAULT_SOCK = os.path.join(OUT, "driver.sock")
CLEAN_ENV = False  # serve --clean-env: drop CLAUDE*/ANTHROPIC_* vars inherited from a parent Claude session

KEYS = {"enter": "\r", "esc": "\x1b", "up": "\x1b[A", "down": "\x1b[B", "tab": "\t",
        "ctrl-c": "\x03", "ctrl-d": "\x04", "space": " "}


class Screen:
    """Tiny VT emulator: enough for Ink-style redraw (cursor up/down/col, erase line/display)."""

    def __init__(self, rows, cols):
        self.rows, self.cols = rows, cols
        self.grid = [[" "] * cols for _ in range(rows)]
        self.r = self.c = 0
        self.state = "ground"
        self.buf = ""
        self.replies = []  # bytes to send back to the child (DSR etc.)
        self.utf = b""

    def text(self):
        lines = ["".join(row).rstrip() for row in self.grid]
        while lines and not lines[-1]:
            lines.pop()
        return "\n".join(lines)

    def _newline(self):
        if self.r == self.rows - 1:
            self.grid.pop(0)
            self.grid.append([" "] * self.cols)
        else:
            self.r += 1

    def _put(self, ch):
        if self.c >= self.cols:
            self.c = 0
            self._newline()
        self.grid[self.r][self.c] = ch
        self.c += 1

    def feed(self, data):
        # incremental utf-8 decode
        self.utf += data
        try:
            s = self.utf.decode("utf-8")
            self.utf = b""
        except UnicodeDecodeError as e:
            if e.start >= len(self.utf) - 3:  # incomplete tail
                s = self.utf[:e.start].decode("utf-8", errors="ignore")
                self.utf = self.utf[e.start:]
            else:
                s = self.utf.decode("utf-8", errors="ignore")
                self.utf = b""
        for ch in s:
            self._ch(ch)

    def _ch(self, ch):
        if self.state == "ground":
            if ch == "\x1b":
                self.state = "esc"
            elif ch == "\r":
                self.c = 0
            elif ch == "\n":
                self._newline()
            elif ch == "\b":
                self.c = max(0, self.c - 1)
            elif ch == "\t":
                self.c = min(self.cols - 1, (self.c // 8 + 1) * 8)
            elif ch >= " " and ch != "\x7f":
                self._put(ch)
        elif self.state == "esc":
            if ch == "[":
                self.state, self.buf = "csi", ""
            elif ch == "]":
                self.state, self.buf = "osc", ""
            elif ch in "()#":
                self.state = "skip1"
            elif ch == "7":
                self.saved = (self.r, self.c); self.state = "ground"
            elif ch == "8":
                self.r, self.c = getattr(self, "saved", (0, 0)); self.state = "ground"
            elif ch == "M":
                self.r = max(0, self.r - 1); self.state = "ground"
            else:
                self.state = "ground"
        elif self.state == "skip1":
            self.state = "ground"
        elif self.state == "osc":
            if ch == "\x07":
                self.state = "ground"
            elif ch == "\x1b":
                self.state = "osc_esc"
        elif self.state == "osc_esc":
            self.state = "ground"
        elif self.state == "csi":
            if "\x40" <= ch <= "\x7e":
                self._csi(self.buf, ch)
                self.state = "ground"
            else:
                self.buf += ch

    def _csi(self, params, final):
        priv = bool(params) and params[0] in "?><="
        nums = [int(x) if x.isdigit() else None for x in re.split(r"[;:]", params.lstrip("?><="))] if params.lstrip("?><=") else []
        n = lambda i, d=1: (nums[i] if len(nums) > i and nums[i] not in (None, 0) else d)
        if priv:
            if final == "c" or final == "n":
                pass
            return
        if final == "A": self.r = max(0, self.r - n(0))
        elif final == "B": self.r = min(self.rows - 1, self.r + n(0))
        elif final == "C": self.c = min(self.cols - 1, self.c + n(0))
        elif final == "D": self.c = max(0, self.c - n(0))
        elif final == "E": self.r = min(self.rows - 1, self.r + n(0)); self.c = 0
        elif final == "F": self.r = max(0, self.r - n(0)); self.c = 0
        elif final == "G": self.c = min(self.cols - 1, n(0) - 1)
        elif final in "Hf":
            self.r = min(self.rows - 1, n(0) - 1); self.c = min(self.cols - 1, n(1) - 1)
        elif final == "d": self.r = min(self.rows - 1, n(0) - 1)
        elif final == "J":
            m = nums[0] if nums and nums[0] is not None else 0
            if m == 0:
                self.grid[self.r][self.c:] = [" "] * (self.cols - self.c)
                for i in range(self.r + 1, self.rows): self.grid[i] = [" "] * self.cols
            elif m == 1:
                for i in range(self.r): self.grid[i] = [" "] * self.cols
                self.grid[self.r][:self.c + 1] = [" "] * (self.c + 1)
            else:
                self.grid = [[" "] * self.cols for _ in range(self.rows)]
        elif final == "K":
            m = nums[0] if nums and nums[0] is not None else 0
            if m == 0: self.grid[self.r][self.c:] = [" "] * (self.cols - self.c)
            elif m == 1: self.grid[self.r][:self.c + 1] = [" "] * (self.c + 1)
            else: self.grid[self.r] = [" "] * self.cols
        elif final == "X":
            k = n(0); self.grid[self.r][self.c:self.c + k] = [" "] * min(k, self.cols - self.c)
        elif final == "L":
            for _ in range(n(0)):
                self.grid.insert(self.r, [" "] * self.cols); self.grid.pop()
        elif final == "M":
            for _ in range(n(0)):
                self.grid.pop(self.r); self.grid.append([" "] * self.cols)
        elif final == "P":
            k = n(0); row = self.grid[self.r]; del row[self.c:self.c + k]; row.extend([" "] * k)
        elif final == "@":
            k = n(0); row = self.grid[self.r]; row[self.c:self.c] = [" "] * k; del row[self.cols:]
        elif final == "n" and nums and nums[0] == 6:
            self.replies.append(f"\x1b[{self.r + 1};{self.c + 1}R".encode())
        elif final == "c":
            self.replies.append(b"\x1b[?1;2c")


ANSI = re.compile(r"\x1b\[[0-9;?<>=:]*[ -/]*[@-~]|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)|\x1b[()#][0-9A-Za-z]|\x1b[=>78M]")


def strip_ansi(s):
    return ANSI.sub("", s).replace("\r\n", "\n").replace("\r", "\n")


class Driver:
    def __init__(self, argv, cwd=None, rows=50, cols=160, env=None):
        self.rows, self.cols = rows, cols
        self.screen = Screen(rows, cols)
        self.lock = threading.Lock()
        self.stream = ""           # rolling stripped text
        self.mark_pos = 0
        self.t0 = time.time()
        self.log = None
        self.raw = None
        self.exit_status = None
        self._prev_rows = []
        self._last_snap = 0
        self.scenario("startup")
        pid, fd = pty.fork()
        if pid == 0:
            if cwd:
                os.chdir(cwd)
            e = {k: v for k, v in os.environ.items() if not (CLEAN_ENV and k.startswith(("CLAUDE", "ANTHROPIC_")))}
            e.update(env or {})
            e.setdefault("TERM", "xterm-256color")
            os.execvpe(argv[0], argv, e)
        self.pid, self.fd = pid, fd
        fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
        self._note(f"spawned pid={pid} argv={argv} cwd={cwd or os.getcwd()} size={rows}x{cols}")
        self.alive = True
        threading.Thread(target=self._reader, daemon=True).start()

    # ---- logging
    def _ts(self):
        return f"{time.time() - self.t0:8.2f}"

    def _w(self, line):
        if self.log:
            self.log.write(line + "\n"); self.log.flush()

    def _note(self, msg):
        self._w(f"[{self._ts()}] ## {msg}")

    def scenario(self, name):
        with self.lock:
            if self.log: self.log.close()
            if self.raw: self.raw.close()
            os.makedirs(OUT, exist_ok=True)
            self.log = open(os.path.join(OUT, f"{name}.log"), "a")
            self.raw = open(os.path.join(OUT, f"{name}.raw"), "ab")
            self._prev_rows = []
            self._w(f"[{self._ts()}] ## scenario {name} (wall {time.strftime('%H:%M:%S')})")

    # ---- io
    def _reader(self):
        while True:
            try:
                r, _, _ = select.select([self.fd], [], [], 0.25)
            except (OSError, ValueError):
                break
            if r:
                try:
                    data = os.read(self.fd, 65536)
                except OSError:
                    break
                if not data:
                    break
                with self.lock:
                    if self.raw: self.raw.write(data)
                    self.screen.feed(data)
                    for rep in self.screen.replies:
                        os.write(self.fd, rep)
                    self.screen.replies = []
                    txt = strip_ansi(data.decode("utf-8", errors="ignore"))
                    self.stream = (self.stream + txt)[-400000:]
                    self._w(f"[{self._ts()}] OUT {txt!r}"[:2000])
            self._snapshot()
        try:
            _, st = os.waitpid(self.pid, 0)
            self.exit_status = st
        except ChildProcessError:
            pass
        self.alive = False
        self._note(f"child exited status={self.exit_status}")

    def _snapshot(self, force=False):
        now = time.time()
        if not force and now - self._last_snap < 1.0:
            return
        with self.lock:
            rows = ["".join(r).rstrip() for r in self.screen.grid]
            if rows == self._prev_rows and not force:
                return
            self._last_snap = now
            prev = self._prev_rows or [""] * len(rows)
            ch = [(i, l) for i, (l, p) in enumerate(zip(rows, prev)) if l != p]
            self._prev_rows = rows
            if ch:
                self._w(f"[{self._ts()}] SCREEN-DIFF ({len(ch)} rows)")
                for i, l in ch:
                    self._w(f"    {i:02d}| {l}")

    def snapshot_full(self):
        with self.lock:
            self._w(f"[{self._ts()}] SCREEN-FULL\n" + "\n".join("    | " + l for l in self.screen.text().split("\n")))

    def write(self, s):
        os.write(self.fd, s.encode())
        self._note(f"IN {s!r}")

    def send(self, text):
        self.write(text)
        time.sleep(0.4)
        self.write("\r")

    def key(self, k):
        self.write(KEYS.get(k.lower(), k))

    def screen_text(self):
        with self.lock:
            return self.screen.text()

    def mark(self):
        with self.lock:
            self.mark_pos = len(self.stream)
        self._note("mark")

    def since(self):
        with self.lock:
            return self.stream[self.mark_pos:]

    def wait(self, pattern, timeout=30, since_mark=False):
        rx = re.compile(pattern, re.S)
        t = time.time()
        while time.time() - t < timeout:
            hay = self.screen_text() + "\n" + (self.since() if since_mark else "")
            if rx.search(hay):
                self._note(f"wait MATCH {pattern!r} after {time.time()-t:.2f}s")
                self.snapshot_full()
                return True, time.time() - t
            if not self.alive:
                break
            time.sleep(0.1)
        self._note(f"wait TIMEOUT {pattern!r} after {time.time()-t:.2f}s")
        self.snapshot_full()
        return False, time.time() - t

    def kill(self):
        try:
            os.kill(self.pid, signal.SIGKILL)
        except OSError:
            pass


def serve(argv, cwd, rows, cols, sock_path):
    os.makedirs(OUT, exist_ok=True)
    if os.path.exists(sock_path):
        os.unlink(sock_path)
    d = Driver(argv, cwd=cwd, rows=rows, cols=cols)
    srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    srv.bind(sock_path)
    srv.listen(4)
    srv.settimeout(0.5)
    stop = False
    while not stop:
        if not d.alive and not os.path.exists(sock_path + ".keep"):
            pass
        try:
            conn, _ = srv.accept()
        except socket.timeout:
            continue
        with conn:
            req = json.loads(conn.makefile().readline())
            op, a = req["op"], req.get("args", [])
            try:
                if op == "scenario": d.scenario(a[0]); rep = "ok"
                elif op == "send": d.send(" ".join(a)); rep = "ok"
                elif op == "type": d.write(" ".join(a)); rep = "ok"
                elif op == "key": d.key(a[0]); rep = "ok"
                elif op == "wait":
                    ok, el = d.wait(a[0], float(a[1]) if len(a) > 1 else 30, "--since-mark" in a)
                    rep = f"{'MATCH' if ok else 'TIMEOUT'} {el:.2f}s"
                elif op == "screen": d.snapshot_full(); rep = d.screen_text()
                elif op == "mark": d.mark(); rep = "ok"
                elif op == "since": rep = d.since()
                elif op == "alive": rep = f"{'alive' if d.alive else 'dead'} status={d.exit_status}"
                elif op == "quit": d.kill(); stop = True; rep = "bye"
                else: rep = f"unknown op {op}"
            except Exception as e:  # keep server alive
                rep = f"ERROR {e!r}"
            conn.sendall(rep.encode())
    srv.close()
    try: os.unlink(sock_path)
    except OSError: pass


def ctl(op, args, sock_path=DEFAULT_SOCK):
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.connect(sock_path)
    s.sendall((json.dumps({"op": op, "args": args}) + "\n").encode())
    out = b""
    while True:
        c = s.recv(65536)
        if not c: break
        out += c
    return out.decode()


if __name__ == "__main__":
    a = sys.argv[1:]
    if not a:
        print(__doc__); sys.exit(2)
    if a[0] == "serve":
        cwd, rows, cols, sock = None, 50, 160, DEFAULT_SOCK
        i = 1
        while i < len(a) and a[i] != "--":
            if a[i] == "--cwd": cwd = a[i + 1]; i += 2
            elif a[i] == "--rows": rows = int(a[i + 1]); i += 2
            elif a[i] == "--cols": cols = int(a[i + 1]); i += 2
            elif a[i] == "--sock": sock = a[i + 1]; i += 2
            elif a[i] == "--clean-env": CLEAN_ENV = True; i += 1
            else: raise SystemExit(f"bad arg {a[i]}")
        serve(a[i + 1:], cwd, rows, cols, sock)
    elif a[0] == "ctl":
        sock = os.environ.get("PTYDRIVER_SOCK", DEFAULT_SOCK)
        print(ctl(a[1], a[2:], sock))
    else:
        print(__doc__)
