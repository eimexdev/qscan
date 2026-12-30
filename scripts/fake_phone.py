#!/usr/bin/env python3
"""Runs `qscan receive` against a made-up phone, over a real iroh connection.

  fake_phone.py QSCAN FOLDER    try good, dropped, damaged, forged and malicious transfers,
                                and leave a small made-up scan in FOLDER
"""
import hashlib, json, math, os, secrets, shutil, socket, struct, subprocess, sys, tempfile, time, zlib


def mat(x, y, z, deg=0.0):
    c, s = math.cos(math.radians(deg)), math.sin(math.radians(deg))
    return [c, 0, -s, 0, 0, 1, 0, 0, s, 0, c, 0, x, y, z, 1]


def surface(id, kind, w, h, at, parent=None, corners=()):
    return dict(id=id, kind=kind, parent=parent, size=[w, h, 0], transform=at, corners=list(corners),
                confidence="high", curve=None)


F = -1.4  # floor height in ARKit space


def room():
    corners = [[-2.5, 0, -2], [2.5, 0, -2], [2.5, 0, 2], [-2.5, 0, 2]]
    return dict(version=1, surfaces=[
        surface("n", "wall", 4.93, 2.5, mat(0, F + 1.25, -2.0, 1.2)),
        surface("s", "wall", 5.0, 2.52, mat(0, F + 1.26, 2.0, 0)),
        surface("e", "wall", 3.9, 2.5, mat(2.5, F + 1.25, 0, 90)),
        surface("w", "wall", 4.0, 2.5, mat(-2.5, F + 1.25, 0, 91)),
        surface("d", "door", 0.86, 2.03, mat(1.6, F + 1.015, 2.0, 0), "s"),
        surface("v", "window", 1.4, 1.1, mat(-0.4, F + 1.5, -2.0, 1.2), "n"),
        surface("f", "floor", 5, 4, mat(0, F, 0), corners=corners),
    ], objects=[
        dict(id="1", category="table", size=[1.6, 0.74, 0.8], transform=mat(-0.4, F + 0.37, -1.5, 2), confidence="high", attributes=["rectangular"]),
        dict(id="2", category="chair", size=[0.55, 0.95, 0.55], transform=mat(-0.4, F + 0.475, -0.7, 170), confidence="medium", attributes=["swivel"]),
        dict(id="3", category="storage", size=[0.9, 1.9, 0.35], transform=mat(-2.3, F + 0.95, 0.8, 90), confidence="high", attributes=["shelf"]),
        dict(id="4", category="sofa", size=[2.0, 0.8, 0.9], transform=mat(1.9, F + 0.4, -0.2, 90), confidence="high", attributes=[]),
    ], sections=[dict(label="bedroom", center=[0, 0, 0])])


def ply():
    """Room shell and table as a mesh, plus one floating scrap."""
    v, f = [], []

    def quad(a, b, d, n=24):
        base = len(v)
        for i in range(n + 1):
            for j in range(n + 1):
                v.append([a[k] + (b[k] - a[k]) * i / n + (d[k] - a[k]) * j / n for k in range(3)])
        for i in range(n):
            for j in range(n):
                p = base + i * (n + 1) + j
                f.append((p, p + n + 1, p + 1)); f.append((p + 1, p + n + 1, p + n + 2))

    T = F + 2.5
    quad((-2.5, F, -2), (2.5, F, -2), (-2.5, F, 2))
    quad((-2.5, F, -2), (2.5, F, -2), (-2.5, T, -2))
    quad((-2.5, F, 2), (2.5, F, 2), (-2.5, T, 2))
    quad((-2.5, F, -2), (-2.5, F, 2), (-2.5, T, -2))
    quad((2.5, F, -2), (2.5, F, 2), (2.5, T, -2))
    quad((-1.2, F + .74, -1.9), (0.4, F + .74, -1.9), (-1.2, F + .74, -1.1))
    f.append((len(v), len(v) + 1, len(v) + 2)); v.extend([[0, 0, 0], [.05, 0, 0], [0, .05, 0]])
    head = f"ply\nformat binary_little_endian 1.0\nelement vertex {len(v)}\nproperty float x\nproperty float y\nproperty float z\nelement face {len(f)}\nproperty list uchar int vertex_indices\nproperty uchar class\nend_header\n"
    return head.encode() + b"".join(struct.pack("<3f", *p) for p in v) + b"".join(struct.pack("<B3iB", 3, *t, 0) for t in f), len(f)


def png(w, h):
    raw = b"".join(b"\0" + bytes([90, 110, 130]) * w for _ in range(h))
    chunk = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">2I5B", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")


def files(id, name):
    mesh, n = ply()
    shots = [dict(file="photos/001.png", width=1080, height=1440, fx=1000.0, fy=1000.0, cx=540.0, cy=720.0, transform=mat(0, 0, 1.5))]
    scan = dict(version=1, id=id, name=name, created="2026-12-23T17:30:00Z", device="Fake iPhone", photos=1, triangles=n)
    j = lambda o: json.dumps(o).encode()
    return [("room.json", j(room())), ("mesh.ply", mesh), ("photos.json", j(shots)), ("photos/001.png", png(1080, 1440)), ("scan.json", j(scan))]


class Phone:
    def __init__(self, addr, hello=b""):
        host, port = addr.rsplit(":", 1)
        self.s = socket.create_connection((host, int(port)), 20)
        self.r = self.s.makefile("rb")

    def ask(self, **k):
        self.s.sendall(json.dumps(k).encode() + b"\n")
        return self.answer()

    def answer(self):
        line = self.r.readline()
        return json.loads(line) if line else None


def listing(fs):
    return [dict(path=p, size=len(d), sha256=hashlib.sha256(d).hexdigest()) for p, d in fs]


def push(addr, token, id, fs, cut=None, spoil=False):
    p = Phone(addr)
    a = p.ask(token=token, op="push", device="Fake iPhone", scan=id, files=listing(fs))
    if not a or not a["ok"]:
        return a, a
    body = b"".join(d[n:] for (_, d), n in zip(fs, a["have"]))
    if spoil:
        body = bytes([body[0] ^ 1]) + body[1:]
    p.s.sendall(body[:cut] if cut else body)
    if cut:
        p.s.close(); return a, None
    return a, p.answer()


class Receiver:
    """`qscan receive`, and a dumbpipe on the phone's end of the connection."""

    def __init__(self, qscan, home, folder):
        self.home = home
        self.run = subprocess.Popen([qscan, "receive", folder, "--timeout", "60"], env=os.environ | {"QSCAN_HOME": home},
                                    stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        assert self.run.stderr.readline().startswith("Ready"), self.run.communicate()
        ticket = [l.split()[2] for l in open(f"{home}/dumbpipe.log") if l.startswith("dumbpipe connect-tcp")][0]
        with socket.create_server(("127.0.0.1", 0)) as s:
            self.addr = "127.0.0.1:%d" % s.getsockname()[1]
        self.pipe = subprocess.Popen([PIPE, "connect-tcp", "--addr", self.addr, ticket], stderr=subprocess.DEVNULL)
        for _ in range(100):
            try:
                socket.create_connection(tuple(self.addr.split(":"))).close(); break
            except OSError:
                time.sleep(0.1)

    def done(self):
        out, err = self.run.communicate(timeout=20)
        self.pipe.kill(); self.pipe.wait()
        return self.run.returncode, out, err


PIPE = shutil.copy(os.path.join(os.path.dirname(__file__), "../blood/tools/dumbpipe"),
                   os.path.join(tempfile.mkdtemp(), "phone.exe" if os.name == "nt" else "phone"))


def dumbpipes():
    if os.name == "nt":  # the phone's own, connect-tcp, is gone by the time this is asked
        found = subprocess.run(["tasklist", "/fo", "csv", "/nh", "/fi", "imagename eq dumbpipe.exe"], capture_output=True, text=True).stdout
        return [l.split(",")[1] for l in found.splitlines() if l.startswith('"dumbpipe')]
    return subprocess.run(["pgrep", "-f", "dumbpipe listen-tcp"], capture_output=True, text=True).stdout.split()


def main():
    qscan, folder = os.path.abspath(sys.argv[1]), sys.argv[2]
    before = dumbpipes()
    with tempfile.TemporaryDirectory() as home:
        token = secrets.token_hex(32)
        with open(f"{home}/config.json", "w") as f:
            json.dump(dict(key=secrets.token_hex(32), token=token), f)

        r = Receiver(qscan, home, folder)
        fs = files("room-a", "Living Room")
        h = dict(op="hello", device="x", scan="", files=[])
        assert Phone(r.addr).ask(token=token, **h)["ok"]
        assert not Phone(r.addr).ask(token="0" * 64, **h)["ok"], "wrong token accepted"

        # Someone who sends a byte now and then is cut off, and doesn't keep the phone out.
        slow = Phone(r.addr)
        began = time.time()
        try:
            while time.time() - began < 25:
                slow.s.sendall(b"x"); time.sleep(0.5)
        except OSError:
            pass
        assert time.time() - began < 20, "a slow stranger held the line"
        assert Phone(r.addr).ask(token=token, **h)["ok"]

        for bad in ["../x", "/etc/x", "a/../../x", ".hidden", "plan.json", "history/1.json", "a//b", "x.part"]:
            assert not push(r.addr, token, "room-a", [(bad, b"x"), fs[-1]])[0]["ok"], bad
        for bad in ["../x", "", "latest", "a/b", ".x"]:
            assert not push(r.addr, token, bad, fs)[0]["ok"], bad
        _, done = push(r.addr, token, "room-a", fs, spoil=True)
        assert not done["ok"] and "damaged" in done["error"], done
        push(r.addr, token, "room-a", fs, cut=20000); time.sleep(1)
        # Its scan.json names a folder that isn't the phone's to move.
        os.makedirs(f"{home}/private")
        other = files("../private", "Hall")
        push(r.addr, token, "room-b", other, cut=20000); time.sleep(1)

        # Ending the command mid-transfer must leave nothing running, and lose nothing.
        r.run.terminate(); r.done(); time.sleep(0.5)
        assert dumbpipes() == before, "dumbpipe outlived qscan"
        r = Receiver(qscan, home, folder)
        a, done = push(r.addr, token, "room-a", fs)
        assert sum(a["have"]) == 20000, a
        assert done["ok"], done
        code, out, err = r.done()
        assert code == 0 and out == f"Living Room is in {folder}\n", (code, out, err)
        for p, d in fs:
            assert open(f"{folder}/{p}", "rb").read() == d, p
        assert os.listdir(f"{home}/scans") == ["room-b"], "an unfinished scan was lost, or a finished one left"
        time.sleep(0.5)
        assert dumbpipes() == before, "dumbpipe outlived qscan"

        # The unfinished one carries on, and then nothing is left.
        r = Receiver(qscan, home, folder + "-b")
        a, done = push(r.addr, token, "room-b", other)
        assert sum(a["have"]) == 20000 and done["ok"], (a, done)
        assert r.done()[0] == 0
        assert os.path.exists(f"{home}/private") and os.path.exists(f"{folder}-b/room.json"), "moved the wrong folder"
        shutil.rmtree(folder + "-b")
        assert not os.path.exists(f"{home}/scans"), "something was left in the inbox"
        time.sleep(0.5)
        assert dumbpipes() == before, "dumbpipe outlived qscan"
    print("all transfer checks passed")


main()
