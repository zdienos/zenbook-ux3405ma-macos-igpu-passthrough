#!/usr/bin/env python3
"""Pembantu input untuk sesi passthrough layar penuh (tanpa dependensi, hanya stdlib).

  lab-input.py touchpad <ready-file>   ubah touchpad (absolut, multitouch) jadi mouse relatif
                                       virtual lewat uinput; path event-nya ditulis ke <ready-file>
  lab-input.py powerkey <stop-file>    tunggu tombol power ditekan, lalu buat <stop-file>
  lab-input.py find <kata>             cetak /dev/input/eventN dari perangkat yang namanya memuat <kata>

Gerak 1 jari = pointer, tap = klik kiri, tap 2 jari / klik fisik 2 jari = klik kanan,
geser 2 jari = scroll.
"""
import fcntl, os, select, struct, sys, time

EV_SYN, EV_KEY, EV_REL, EV_ABS = 0, 1, 2, 3
REL_X, REL_Y, REL_HWHEEL, REL_WHEEL = 0, 1, 6, 8
BTN_LEFT, BTN_RIGHT, KEY_POWER = 0x110, 0x111, 116
ABS_MT_SLOT, ABS_MT_POSITION_X, ABS_MT_POSITION_Y, ABS_MT_TRACKING_ID = 0x2f, 0x35, 0x36, 0x39
EVFMT = "llHHi"; EVSZ = struct.calcsize(EVFMT)
EVIOCGRAB = 0x40044590
UI_SET_EVBIT, UI_SET_KEYBIT, UI_SET_RELBIT = 0x40045564, 0x40045565, 0x40045566
UI_DEV_SETUP, UI_DEV_CREATE, UI_DEV_DESTROY = 0x405c5503, 0x5501, 0x5502
VNAME = "igpu-lab virtual mouse"


def devices():
    """[(name, eventpath)] dari /proc/bus/input/devices."""
    out, name = [], None
    for line in open("/proc/bus/input/devices"):
        if line.startswith("N: Name="):
            name = line.split("=", 1)[1].strip().strip('"')
        elif line.startswith("H: Handlers=") and name is not None:
            ev = [h for h in line.split("=", 1)[1].split() if h.startswith("event")]
            if ev:
                out.append((name, "/dev/input/" + ev[0]))
            name = None
    return out


def find(word):
    for name, path in devices():
        if word.lower() in name.lower():
            return path
    return None


class Converter:
    """Logika murni touchpad -> gerak relatif; emit(type, code, value) dipanggil untuk tiap event keluar."""
    SPEED = 1.6          # pengali gerak (unit touchpad -> piksel)
    SCROLL_STEP = 60     # unit touchpad per satu langkah scroll
    TAP_MS = 200
    TAP_MOVE = 40

    def __init__(self, emit):
        self.emit = emit
        self.slot = 0
        self.pos = {}        # slot -> [x, y] saat ini
        self.last = {}       # slot -> [x, y] pada laporan sebelumnya
        self.prev_n = 0
        self.fx = self.fy = 0.0
        self.scroll = 0.0
        self.down_t = None; self.down_xy = None; self.moved = 0.0; self.max_n = 0
        self.btn = 0         # tombol fisik (clickpad)
        self.btn_code = BTN_LEFT

    def feed(self, etype, code, value, now=None):
        now = time.monotonic() if now is None else now
        if etype == EV_ABS:
            if code == ABS_MT_SLOT:
                self.slot = value
            elif code == ABS_MT_TRACKING_ID:
                if value < 0:
                    self.pos.pop(self.slot, None); self.last.pop(self.slot, None)
                else:
                    self.pos.setdefault(self.slot, [None, None])
            elif code == ABS_MT_POSITION_X and self.slot in self.pos:
                self.pos[self.slot][0] = value
            elif code == ABS_MT_POSITION_Y and self.slot in self.pos:
                self.pos[self.slot][1] = value
        elif etype == EV_KEY and code == BTN_LEFT:
            if value == 1:
                self.btn_code = BTN_RIGHT if len(self.pos) >= 2 else BTN_LEFT
            if value in (0, 1) and value != self.btn:
                self.btn = value
                self.emit(EV_KEY, self.btn_code, value); self.emit(EV_SYN, 0, 0)
                self.down_t = None      # klik fisik bukan tap
        elif etype == EV_SYN and code == 0:
            self.report(now)

    def report(self, now):
        ready = {s: p for s, p in self.pos.items() if p[0] is not None and p[1] is not None}
        n = len(ready)
        if n != self.prev_n:                         # jumlah jari berubah: jangan loncat
            if self.prev_n == 0 and n > 0:
                p = next(iter(ready.values()))
                self.down_t, self.down_xy, self.moved, self.max_n = now, tuple(p), 0.0, n
            self.max_n = max(self.max_n, n)
            if n == 0 and self.down_t is not None:
                if (now - self.down_t) * 1000 <= self.TAP_MS and self.moved <= self.TAP_MOVE and not self.btn:
                    b = BTN_RIGHT if self.max_n >= 2 else BTN_LEFT
                    self.emit(EV_KEY, b, 1); self.emit(EV_SYN, 0, 0)
                    self.emit(EV_KEY, b, 0); self.emit(EV_SYN, 0, 0)
                self.down_t = None
            self.last = {s: list(p) for s, p in ready.items()}
            self.prev_n = n; self.scroll = 0.0
            return
        if n == 0:
            return
        dxs, dys = [], []
        for s, p in ready.items():
            l = self.last.get(s)
            if l:
                dxs.append(p[0] - l[0]); dys.append(p[1] - l[1])
            self.last[s] = list(p)
        if not dxs:
            return
        dx, dy = sum(dxs) / len(dxs), sum(dys) / len(dys)
        self.moved += abs(dx) + abs(dy)
        out = False
        if n == 1:
            self.fx += dx * self.SPEED; self.fy += dy * self.SPEED
            ix, iy = int(self.fx), int(self.fy)
            self.fx -= ix; self.fy -= iy
            if ix: self.emit(EV_REL, REL_X, ix); out = True
            if iy: self.emit(EV_REL, REL_Y, iy); out = True
        elif n == 2:
            self.scroll += dy
            steps = int(self.scroll / self.SCROLL_STEP)
            if steps:
                self.scroll -= steps * self.SCROLL_STEP
                self.emit(EV_REL, REL_WHEEL, steps); out = True     # arah "natural" seperti macOS
        if out:
            self.emit(EV_SYN, 0, 0)


def run_touchpad(ready_file):
    src = find("Touchpad")
    if not src:
        print("touchpad tidak ditemukan", file=sys.stderr); return 1
    fd = os.open(src, os.O_RDONLY)
    ui = os.open("/dev/uinput", os.O_WRONLY | os.O_NONBLOCK)
    for bit in (EV_KEY, EV_REL, EV_SYN):
        fcntl.ioctl(ui, UI_SET_EVBIT, bit)
    for b in (BTN_LEFT, BTN_RIGHT):
        fcntl.ioctl(ui, UI_SET_KEYBIT, b)
    for r in (REL_X, REL_Y, REL_WHEEL, REL_HWHEEL):
        fcntl.ioctl(ui, UI_SET_RELBIT, r)
    fcntl.ioctl(ui, UI_DEV_SETUP, struct.pack("HHHH80sI", 0x03, 0x1209, 0x1ab0, 1, VNAME.encode(), 0))
    fcntl.ioctl(ui, UI_DEV_CREATE)
    try:
        path = None
        for _ in range(50):
            path = find(VNAME)
            if path: break
            time.sleep(0.1)
        if not path:
            print("mouse virtual tidak muncul", file=sys.stderr); return 1
        fcntl.ioctl(fd, EVIOCGRAB, 1)          # supaya Linux tidak ikut memakai touchpad
        with open(ready_file, "w") as f:
            f.write(path + "\n")
        print(f"touchpad {src} -> {path}", flush=True)

        def emit(t, c, v):
            now = time.time()
            os.write(ui, struct.pack(EVFMT, int(now), int((now % 1) * 1e6), t, c, v))
        conv = Converter(emit)
        while True:
            data = os.read(fd, EVSZ * 64)
            for i in range(0, len(data) - EVSZ + 1, EVSZ):
                _, _, t, c, v = struct.unpack_from(EVFMT, data, i)
                conv.feed(t, c, v)
    finally:
        try: fcntl.ioctl(ui, UI_DEV_DESTROY)
        except OSError: pass


def run_powerkey(stop_file):
    fds = []
    for name, path in devices():
        if "power button" in name.lower():
            try: fds.append(os.open(path, os.O_RDONLY))
            except OSError: pass
    if not fds:
        print("tombol power tidak ditemukan", file=sys.stderr); return 1
    print(f"memantau {len(fds)} tombol power", flush=True)
    while True:
        r, _, _ = select.select(fds, [], [])
        for fd in r:
            data = os.read(fd, EVSZ * 16)
            for i in range(0, len(data) - EVSZ + 1, EVSZ):
                _, _, t, c, v = struct.unpack_from(EVFMT, data, i)
                if t == EV_KEY and c == KEY_POWER and v == 1:
                    open(stop_file, "w").write("power\n")
                    print("tombol power ditekan", flush=True)
                    return 0


def selftest():
    out = []
    c = Converter(lambda t, k, v: out.append((t, k, v)))
    def touch(slot, x, y, tid, t):
        c.feed(EV_ABS, ABS_MT_SLOT, slot, t); c.feed(EV_ABS, ABS_MT_TRACKING_ID, tid, t)
        if tid >= 0:
            c.feed(EV_ABS, ABS_MT_POSITION_X, x, t); c.feed(EV_ABS, ABS_MT_POSITION_Y, y, t)
    def move(slot, x, y, t):
        c.feed(EV_ABS, ABS_MT_SLOT, slot, t); c.feed(EV_ABS, ABS_MT_POSITION_X, x, t); c.feed(EV_ABS, ABS_MT_POSITION_Y, y, t)
    syn = lambda t: c.feed(EV_SYN, 0, 0, t)
    # 1) gerak satu jari 100 unit ke kanan, 50 ke bawah
    touch(0, 1000, 1000, 5, 0.0); syn(0.0)
    for i in range(1, 11):
        move(0, 1000 + 10 * i, 1000 + 5 * i, 0.01 * i + 0.3); syn(0.01 * i + 0.3)
    touch(0, 0, 0, -1, 1.0); syn(1.0)
    dx = sum(v for t, k, v in out if t == EV_REL and k == REL_X); dy = sum(v for t, k, v in out if t == EV_REL and k == REL_Y)
    assert dx == 160 and dy == 80, (dx, dy)
    assert not [e for e in out if e[0] == EV_KEY], "gerak panjang tidak boleh jadi klik"
    # 2) tap singkat = klik kiri
    out.clear(); touch(0, 500, 500, 6, 2.0); syn(2.0); touch(0, 0, 0, -1, 2.08); syn(2.08)
    assert [e for e in out if e[0] == EV_KEY] == [(EV_KEY, BTN_LEFT, 1), (EV_KEY, BTN_LEFT, 0)], out
    # 3) tap dua jari = klik kanan
    out.clear(); touch(0, 500, 500, 7, 3.0); touch(1, 900, 500, 8, 3.0); syn(3.0)
    touch(0, 0, 0, -1, 3.05); touch(1, 0, 0, -1, 3.05); syn(3.05)
    assert [e for e in out if e[0] == EV_KEY] == [(EV_KEY, BTN_RIGHT, 1), (EV_KEY, BTN_RIGHT, 0)], out
    # 4) geser dua jari = scroll, tanpa gerak pointer
    out.clear(); touch(0, 500, 500, 9, 4.0); touch(1, 900, 500, 10, 4.0); syn(4.0)
    for i in range(1, 7):
        move(0, 500, 500 + 30 * i, 4.5 + i * 0.01); move(1, 900, 500 + 30 * i, 4.5 + i * 0.01); syn(4.5 + i * 0.01)
    touch(0, 0, 0, -1, 5.5); touch(1, 0, 0, -1, 5.5); syn(5.5)
    assert sum(v for t, k, v in out if t == EV_REL and k == REL_WHEEL) == 3, out
    assert not [e for e in out if e[0] == EV_REL and e[1] in (REL_X, REL_Y)]
    # 5) jari kedua turun saat jari pertama diam: tidak ada loncatan
    out.clear(); touch(0, 100, 100, 11, 6.0); syn(6.0); touch(1, 3000, 2000, 12, 6.5); syn(6.5)
    touch(1, 0, 0, -1, 7.0); syn(7.0); move(0, 101, 100, 7.1); syn(7.1)
    assert sum(abs(v) for t, k, v in out if t == EV_REL) <= 2, out
    # 6) klik fisik
    out.clear(); touch(0, 100, 100, 13, 8.0); syn(8.0); c.feed(EV_KEY, BTN_LEFT, 1, 8.1); c.feed(EV_KEY, BTN_LEFT, 0, 8.2)
    touch(0, 0, 0, -1, 8.25); syn(8.25)
    assert [e for e in out if e[0] == EV_KEY] == [(EV_KEY, BTN_LEFT, 1), (EV_KEY, BTN_LEFT, 0)], out
    print("selftest OK")


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    if cmd == "touchpad" and len(sys.argv) == 3: sys.exit(run_touchpad(sys.argv[2]) or 0)
    if cmd == "powerkey" and len(sys.argv) == 3: sys.exit(run_powerkey(sys.argv[2]) or 0)
    if cmd == "find" and len(sys.argv) == 3:
        p = find(sys.argv[2]); print(p or ""); sys.exit(0 if p else 1)
    if cmd == "selftest": selftest(); sys.exit(0)
    print(__doc__); sys.exit(2)
