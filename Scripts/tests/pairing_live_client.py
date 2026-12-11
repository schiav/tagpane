#!/usr/bin/env python3
"""Cliente WSS de teste do pareamento (S07). Só biblioteca padrão. Dois modos:

  harness  Sobe `monitor-serve --control-stdin` e percorre: hello (pair-request) -> PIN errado -> PIN
           certo -> aprovação SIMULADA (comando `approve` no stdin do harness) -> paired -> stop; depois
           recusa simulada, mensagem malformada, mensagem grande e socket sem hello.
  app      Contra um servidor já no ar (o app real): hello -> PIN errado (AUTH_FAILED + 1008) e
           mensagem malformada (BAD_MESSAGE). O PIN certo não é testável aqui: o app não tem canal de
           aprovação remoto, de propósito (a aprovação é um clique no menu).

Valida o TLS com a CA da POC (--ca). Saída: "ok   - ..." / "FAIL - ..." e o total; rc != 0 se falhar.
"""
import argparse
import base64
import json
import os
import re
import select
import socket
import ssl
import struct
import subprocess
import sys
import threading
import time

PASS = 0
FAIL = 0


def ok(msg):
    global PASS
    PASS += 1
    print(f"ok   - {msg}", flush=True)


def bad(msg):
    global FAIL
    FAIL += 1
    print(f"FAIL - {msg}", flush=True)


def check(cond, msg, detail=""):
    if cond:
        ok(msg)
    else:
        bad(f"{msg} {detail}".strip())


CAPS = {
    "userAgent": "SYNTHETIC-TEST-CLIENT",
    "secureContext": True,
    "rtcPeerConnection": True,
    "mediaStream": True,
    "videoSrcObject": True,
    "promises": True,
    "getStats": True,
}


def pair_request(pin):
    return json.dumps({"v": 1, "type": "pair-request", "pin": pin, "capabilities": CAPS})


class WS:
    def __init__(self, host, port, ca, origin=None, host_header=None):
        self.host, self.port = host, port
        ctx = ssl.create_default_context(cafile=ca)
        ctx.minimum_version = ssl.TLSVersion.TLSv1_2
        raw = socket.create_connection((host, port), timeout=10)
        self.sock = ctx.wrap_socket(raw, server_hostname=host)
        self.buf = b""
        self.origin = origin or f"https://{host}:{port}"
        self.host_header = host_header or f"{host}:{port}"
        self.closed = None  # código do close recebido

    def handshake(self):
        key = base64.b64encode(os.urandom(16)).decode()
        req = (
            f"GET /signal HTTP/1.1\r\nHost: {self.host_header}\r\nOrigin: {self.origin}\r\n"
            f"Upgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: {key}\r\n"
            "Sec-WebSocket-Version: 13\r\n\r\n"
        )
        self.sock.sendall(req.encode())
        head = b""
        while b"\r\n\r\n" not in head:
            chunk = self.sock.recv(4096)
            if not chunk:
                break
            head += chunk
        header, _, rest = head.partition(b"\r\n\r\n")
        self.buf = rest
        status = header.split(b"\r\n", 1)[0].decode(errors="replace")
        return status

    def send_text(self, text):
        data = text.encode()
        self._send_frame(0x1, data)

    def _send_frame(self, opcode, data):
        mask = os.urandom(4)
        n = len(data)
        if n < 126:
            head = struct.pack("!BB", 0x80 | opcode, 0x80 | n)
        elif n < 65536:
            head = struct.pack("!BBH", 0x80 | opcode, 0x80 | 126, n)
        else:
            head = struct.pack("!BBQ", 0x80 | opcode, 0x80 | 127, n)
        masked = bytes(b ^ mask[i % 4] for i, b in enumerate(data))
        self.sock.sendall(head + mask + masked)

    def _read(self, n, deadline):
        while len(self.buf) < n:
            remaining = deadline - time.time()
            if remaining <= 0:
                raise TimeoutError()
            self.sock.settimeout(remaining)
            try:
                chunk = self.sock.recv(65536)
            except (ssl.SSLError, ConnectionError, OSError) as e:
                if isinstance(e, socket.timeout) or "timed out" in str(e):
                    raise TimeoutError()
                return None
            if not chunk:
                return None
            self.buf += chunk
        out, self.buf = self.buf[:n], self.buf[n:]
        return out

    def recv(self, timeout=5.0):
        """('text', str) | ('close', code) | ('eof', None) | ('timeout', None)."""
        deadline = time.time() + timeout
        while True:
            try:
                h = self._read(2, deadline)
                if h is None:
                    return ("eof", None)
                opcode, ln = h[0] & 0x0F, h[1] & 0x7F
                if ln == 126:
                    ext = self._read(2, deadline)
                    ln = struct.unpack("!H", ext)[0] if ext else 0
                elif ln == 127:
                    ext = self._read(8, deadline)
                    ln = struct.unpack("!Q", ext)[0] if ext else 0
                payload = self._read(ln, deadline) if ln else b""
                if payload is None:
                    return ("eof", None)
            except TimeoutError:
                return ("timeout", None)
            if opcode == 0x1:
                return ("text", payload.decode())
            if opcode == 0x8:
                self.closed = struct.unpack("!H", payload[:2])[0] if len(payload) >= 2 else 1005
                return ("close", self.closed)
            if opcode == 0x9:
                self._send_frame(0xA, payload)

    def wait_close(self, timeout=5.0):
        """Descarta mensagens até o close; devolve o código (ou 'eof'/'timeout')."""
        end = time.time() + timeout
        while time.time() < end:
            kind, val = self.recv(max(0.1, end - time.time()))
            if kind == "close":
                return val
            if kind in ("eof", "timeout"):
                return kind
        return "timeout"

    def close(self):
        try:
            self.sock.close()
        except OSError:
            pass


def open_ws(args, **kw):
    ws = WS(args.host, args.port, args.ca, **kw)
    status = ws.handshake()
    if " 101 " not in status:
        raise RuntimeError(f"upgrade falhou: {status}")
    return ws


def msg_of(ws, timeout=5.0):
    kind, val = ws.recv(timeout)
    if kind != "text":
        return {"_kind": kind, "_val": val}
    return json.loads(val)


# ---------------------------------------------------------------- harness (monitor-serve)

class Harness:
    def __init__(self, args):
        cmd = [
            args.serve_bin, "--host", args.host, "--port", str(args.port), "--tls-dir", args.tls_dir,
            "--receiver-dir", args.receiver_dir, "--control-stdin",
        ]
        self.proc = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        assert self.proc.stdin and self.proc.stdout and self.proc.stderr
        self.err_lines = []
        self._ebuf = b""
        threading.Thread(target=self._drain_err, daemon=True).start()
        self.out = b""
        first = self.readline(15)
        if not first or "ouvindo" not in first:
            raise RuntimeError(f"monitor-serve não subiu: {first!r} / {b''.join(self.err_lines)!r}")

    def _drain_err(self):
        for line in self.proc.stderr:
            self.err_lines.append(line)

    def readline(self, timeout=5):
        end = time.time() + timeout
        fd = self.proc.stdout.fileno()
        while b"\n" not in self.out:
            remaining = end - time.time()
            if remaining <= 0:
                return None
            r, _, _ = select.select([fd], [], [], remaining)
            if r:
                chunk = os.read(fd, 4096)
                if not chunk:
                    return None
                self.out += chunk
        line, _, self.out = self.out.partition(b"\n")
        return line.decode()

    def cmd(self, line, timeout=5):
        self.proc.stdin.write((line + "\n").encode())
        self.proc.stdin.flush()
        return self.readline(timeout)

    def pin(self):
        r = self.cmd("pin")
        m = re.fullmatch(r"PIN (\d{6})", r or "")
        return m.group(1) if m else None

    def wait_phase(self, phase, timeout=6):
        end = time.time() + timeout
        while time.time() < end:
            r = self.cmd("state") or ""
            if f"phase={phase}" in r:
                return True
            time.sleep(0.2)
        return False

    def shutdown(self):
        try:
            self.proc.stdin.write(b"quit\n")
            self.proc.stdin.flush()
            self.proc.wait(timeout=8)
        except Exception:
            self.proc.kill()


def run_harness(args):
    h = Harness(args)
    used_pins = set()
    try:
        check(h.wait_phase("SOURCE_READY"), "harness: fonte pronta (SOURCE_READY) ao subir")
        right = h.pin()
        check(right is not None, "harness: o PIN existe (6 dígitos)")
        used_pins.add(right)

        # 1) hello com PIN errado: AUTH_FAILED e close 1008
        ws = open_ws(args)
        wrong = "000000" if right != "000000" else "111111"
        ws.send_text(pair_request(wrong))
        m = msg_of(ws)
        check(m.get("type") == "error" and m.get("code") == "AUTH_FAILED", "PIN errado => error AUTH_FAILED", str(m))
        check(wrong not in json.dumps(m), "a resposta de erro não ecoa o PIN enviado")
        check(ws.wait_close() == 1008, "PIN errado => close 1008")
        ws.close()

        # 2) PIN certo => pair-pending; aprovação simulada => paired
        ws = open_ws(args)
        ws.send_text(pair_request(right))
        m = msg_of(ws)
        check(m == {"v": 1, "type": "pair-pending"}, "PIN certo => pair-pending", str(m))
        check((h.cmd("state") or "").find("pending=true") >= 0, "o host registra o pedido pendente")
        check(h.cmd("approve") == "OK", "aprovação simulada (approve) => OK")
        m = msg_of(ws)
        sid = m.get("sessionId", "")
        check(m.get("type") == "paired" and re.fullmatch(r"[0-9a-f]{32}", sid or "") is not None, "aprovado => paired com sessionId", str(m))
        check((h.cmd("state") or "").find("phase=NEGOTIATING") >= 0, "o host fica em NEGOTIATING (pareado, aguardando vídeo)")
        ws.send_text(json.dumps({"v": 1, "type": "receiver-ready", "sessionId": sid}))
        kind, _ = ws.recv(0.7)
        check(kind == "timeout", "receiver-ready é aceito (nenhum erro nem close)")
        ws.send_text(json.dumps({"v": 1, "type": "stop", "sessionId": sid, "reason": "USER_STOP"}))
        check(ws.wait_close() == 1000, "stop do receptor => close 1000")
        ws.close()
        check(h.wait_phase("SOURCE_READY"), "depois do stop o host volta a SOURCE_READY")

        # 3) recusa simulada
        pin2 = h.pin()
        used_pins.add(pin2)
        check(pin2 is not None and pin2 != right, "novo PIN depois da sessão (o anterior não vale mais)")
        ws = open_ws(args)
        ws.send_text(pair_request(right))
        m = msg_of(ws)
        check(m.get("code") == "AUTH_FAILED", "o PIN consumido não serve de novo", str(m))
        ws.close()
        pin2 = h.pin() or pin2
        used_pins.add(pin2)
        ws = open_ws(args)
        ws.send_text(pair_request(pin2))
        check(msg_of(ws).get("type") == "pair-pending", "PIN novo => pair-pending")
        check(h.cmd("reject") == "OK", "recusa simulada (reject) => OK")
        m = msg_of(ws)
        check(m.get("type") == "error" and m.get("code") == "USER_REJECTED", "recusado => error USER_REJECTED", str(m))
        check(ws.wait_close() == 1008, "recusado => close 1008")
        ws.close()
        check(h.wait_phase("SOURCE_READY"), "depois de recusar, a fonte segue pronta")

        # 4) mensagem malformada e fora de ordem
        ws = open_ws(args)
        ws.send_text("{")
        m = msg_of(ws)
        check(m.get("code") == "BAD_MESSAGE", "JSON inválido => BAD_MESSAGE", str(m))
        check(ws.wait_close() == 1008, "JSON inválido => close 1008")
        ws.close()
        ws = open_ws(args)
        ws.send_text(json.dumps({"v": 1, "type": "stop", "sessionId": "a" * 32, "reason": "USER_STOP"}))
        m = msg_of(ws)
        check(m.get("code") == "AUTH_FAILED", "mensagem de sessão antes de parear => AUTH_FAILED", str(m))
        ws.close()

        # 5) mensagem acima de 128 KiB
        ws = open_ws(args)
        try:
            ws.send_text(json.dumps({"v": 1, "type": "answer", "sessionId": "a" * 32, "sdp": "a" * 140000}))
        except (BrokenPipeError, ConnectionError, ssl.SSLError):
            pass  # o servidor fechou (1009) antes de terminarmos de enviar: esperado
        code = ws.wait_close()
        check(code in (1009, "eof"), "mensagem > 128 KiB fecha a conexão (1009)", f"({code})")
        ws.close()

        # 6) sem hello em 5 s => close 1008
        ws = open_ws(args)
        t0 = time.time()
        code = ws.wait_close(timeout=9)
        dt = time.time() - t0
        check(code == 1008 and 4.0 <= dt <= 7.5, "sem hello em 5 s => close 1008", f"(code={code}, {dt:.1f}s)")
        ws.close()

        # 7) o PIN nunca vai para o log do host (stderr)
        time.sleep(0.3)
        log = b"".join(h.err_lines).decode(errors="replace")
        leaked = [p for p in used_pins | {wrong} if p and p in log]
        check(len(log) > 0 and not leaked, "o log do host não contém nenhum PIN (certo ou errado)", f"(vazou: {leaked})")
        check("pair-failed" in log and "approved" in log and "rejected" in log, "o log registra pair-failed, approved e rejected")
    finally:
        h.shutdown()


# ---------------------------------------------------------------- app real

def run_app(args):
    ws = open_ws(args)
    ws.send_text(pair_request("000000"))
    m = msg_of(ws)
    check(m.get("type") == "error" and m.get("code") == "AUTH_FAILED", "app: PIN errado => AUTH_FAILED", str(m))
    check(ws.wait_close() == 1008, "app: PIN errado => close 1008")
    ws.close()
    ws = open_ws(args)
    ws.send_text("{")
    check(msg_of(ws).get("code") == "BAD_MESSAGE", "app: JSON inválido => BAD_MESSAGE")
    ws.close()
    bad_origin = WS(args.host, args.port, args.ca, origin="https://evil.example")
    status = bad_origin.handshake()
    check(" 403 " in status, "app: Origin errado => 403", status)
    bad_origin.close()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("mode", choices=["harness", "app"])
    ap.add_argument("--host", default=os.environ.get("HOST_IP"), help="IPv4 da LAN (padrão: HOST_IP)")
    ap.add_argument("--port", type=int, default=8443)
    ap.add_argument("--ca", required=True)
    ap.add_argument("--serve-bin")
    ap.add_argument("--tls-dir")
    ap.add_argument("--receiver-dir")
    args = ap.parse_args()
    if not args.host:
        ap.error("informe --host ou defina HOST_IP")
    if args.mode == "harness":
        run_harness(args)
    else:
        run_app(args)
    print("---")
    print(f"{PASS} ok, {FAIL} falhas")
    sys.exit(1 if FAIL else 0)


if __name__ == "__main__":
    main()
