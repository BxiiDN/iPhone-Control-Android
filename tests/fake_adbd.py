#!/usr/bin/env python3
"""adbd tiruan untuk uji app di simulator: memutar ulang data yang direkam dari Android sungguhan.

usage: fake_adbd.py <port> <folder fixtures> [log]
Fixtures: info.txt, apps.txt, <paket>.png, video.rec (dibuat dengan tests/cli.cpp).
"""
import os, socket, struct, sys, threading, time
port, fx = int(sys.argv[1]), sys.argv[2]
log = open(sys.argv[3], 'w', buffering=1) if len(sys.argv) > 3 else sys.stdout
CNXN, OPEN, OKAY, CLSE, WRTE = (struct.unpack('<I', x)[0] for x in (b'CNXN', b'OPEN', b'OKAY', b'CLSE', b'WRTE'))
rd = lambda f, m='rb': open(os.path.join(fx, f), m).read()
utf = lambda s: struct.pack('>H', len(s.encode())) + s.encode()
rec = lambda t, b: t + struct.pack('>I', len(b)) + b

class Conn:
    def __init__(self, s):
        self.s, self.wl, self.streams, self.next = s, threading.Lock(), {}, 1
    def send(self, cmd, a, b, d=b''):
        with self.wl: self.s.sendall(struct.pack('<6I', cmd, a, b, len(d), sum(d) & 0xffffffff, cmd ^ 0xffffffff) + d)
    def recvn(self, n):
        b = b''
        while len(b) < n:
            x = self.s.recv(n - len(b))
            if not x: raise EOFError
            b += x
        return b
    def run(self):
        try:
            while True:
                cmd, a, b, n, _, _ = struct.unpack('<6I', self.recvn(24)); d = self.recvn(n)
                if cmd == CNXN: self.send(CNXN, 0x01000001, 1 << 20, b'device::ro.product.name=x;ro.product.model=Pixel;features=shell_v2,cmd')
                elif cmd == OPEN: self.open(a, d.rstrip(b'\0').decode())
                elif cmd == OKAY and b in self.streams: self.streams[b].ack.release()
                elif cmd == WRTE and b in self.streams: self.send(OKAY, b, a); self.streams[b].feed(d)
                elif cmd == CLSE and b in self.streams: self.streams.pop(b).dead = True
        except (EOFError, OSError): log.write('disconnect\n')
        for s in self.streams.values(): s.dead = True; s.ack.release()
    def open(self, remote, svc):
        log.write(f'open {svc[:400]}\n')
        lid = self.next; self.next += 1
        s = Stream(self, lid, remote, svc); self.streams[lid] = s
        if 'com.genymobile.scrcpy.Server' in svc:  # daftarkan sebelum membalas: soketnya bisa dibuka seketika
            Stream.kinds = ['video'] + ([] if 'audio=false' in svc else ['audio']) + ['control']
        self.send(OKAY, lid, remote); threading.Thread(target=s.go, daemon=True).start()

class Stream:
    kinds = []
    def __init__(self, c, lid, rid, svc):
        self.c, self.lid, self.rid, self.svc, self.dead = c, lid, rid, svc, False
        self.ack, self.inp, self.cv = threading.Semaphore(0), b'', threading.Condition()
    def feed(self, d):
        with self.cv: self.inp += d; self.cv.notify_all()
    def take(self, n):
        with self.cv:
            while len(self.inp) < n:
                if self.dead: raise EOFError
                self.cv.wait(0.5)
            r, self.inp = self.inp[:n], self.inp[n:]; return r
    def out(self, d):
        for i in range(0, len(d), 1 << 18):
            if self.dead: raise EOFError
            self.c.send(WRTE, self.lid, self.rid, d[i:i + (1 << 18)]); self.ack.acquire()
    def go(self):
        try: self.serve()
        except (EOFError, OSError): return
        if not self.dead: self.c.send(CLSE, self.lid, self.rid)
    def serve(self):
        v = self.svc
        if v == 'sync:':
            while True:
                op, n = struct.unpack('<4sI', self.take(8))
                if op == b'DONE': self.out(b'OKAY\0\0\0\0')
                elif op == b'QUIT': return
                else: self.take(n)
        elif v.startswith('exec:'):
            apps = [l.split('\t') for l in rd('apps.txt').decode().splitlines()]
            self.out(b'IDD1' + rec(b'T', struct.pack('>ii3I', 0, 3, 0xff343e65, 0xff100f19, 0xffadc1e4)) +
                     b''.join(rec(b'A', struct.pack('>qB', 1, 1) + utf(p) + utf(n)) for p, n, _ in apps) + rec(b'E', b''))
            ad = {p: int(a) for p, _, a in apps}; line = b''
            while True:
                ch = self.take(1)
                if ch != b'\n': line += ch; continue
                if not line: return
                p = line.decode(); line = b''; f = os.path.join(fx, p + '.png')
                self.out(rec(b'I', utf(p) + bytes([ad.get(p, 0)]) + (open(f, 'rb').read() if os.path.exists(f) else b'')))
        elif 'com.genymobile.scrcpy.Server' in v:
            while not self.dead: time.sleep(0.2)
        elif v.startswith('localabstract:'):
            kind = Stream.kinds.pop(0); log.write(f'socket {kind}\n')
            if kind == 'video':
                self.out(b'\0' + b'Pixel'.ljust(64, b'\0') + b'h264'); d = rd('video.rec'); i = 0
                while i < len(d):
                    n = 0 if d[i] & 0x80 else struct.unpack('>I', d[i + 8:i + 12])[0]
                    self.out(d[i:i + 12 + n]); i += 12 + n; time.sleep(0.03)
                while not self.dead: time.sleep(0.2)
            elif kind == 'audio':
                self.out(b'\0raw')
                while True: self.out(struct.pack('>QI', 1, 3840) + b'\0' * 3840); time.sleep(0.02)
            else:
                while True: log.write('control ' + self.take(1).hex() + '\n')
        elif v.startswith('shell:'):
            if 'ro.serialno' in v: self.out(rd('info.txt'))

srv = socket.create_server(('127.0.0.1', port)); log.write('ready\n')
while True:
    s, _ = srv.accept(); s.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1); threading.Thread(target=Conn(s).run, daemon=True).start()
