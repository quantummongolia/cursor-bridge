#!/usr/bin/env python3
"""Test the Cursor Bridge firmware over USB serial (stdlib only).

Usage:
  python3 tools/esp_test.py status
  python3 tools/esp_test.py square          # move the tablet cursor in a square
  python3 tools/esp_test.py click
  python3 tools/esp_test.py type "hello world"
  python3 tools/esp_test.py scroll -3       # negative = down
  python3 tools/esp_test.py home            # Meta+Enter (Android home)
"""
import glob
import os
import struct
import sys
import termios
import time

SYNC = 0xA5
T_KEYBOARD, T_MOUSE, T_CONSUMER, T_RELEASE, T_PING = 0x01, 0x02, 0x03, 0x04, 0x10
T_STATUS = 0x80

MOD_LSHIFT, MOD_LGUI = 0x02, 0x08


def find_port():
    ports = sorted(glob.glob("/dev/cu.usbmodem*"))
    if not ports:
        sys.exit("ESP32 not found: no /dev/cu.usbmodem* port")
    return ports[0]


def open_port(path):
    fd = os.open(path, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
    attrs = termios.tcgetattr(fd)
    attrs[0] = 0                      # iflag
    attrs[1] = 0                      # oflag
    attrs[2] = termios.CS8 | termios.CREAD | termios.CLOCAL
    attrs[3] = 0                      # lflag (raw)
    attrs[4] = attrs[5] = termios.B115200
    termios.tcsetattr(fd, termios.TCSANOW, attrs)
    return fd


def frame(ftype, payload=b""):
    body = bytes([ftype, len(payload)]) + payload
    x = 0
    for b in body:
        x ^= b
    return bytes([SYNC]) + body + bytes([x])


def send(fd, ftype, payload=b""):
    os.write(fd, frame(ftype, payload))


def keyboard(fd, mods=0, keys=()):
    keys = list(keys)[:6] + [0] * (6 - len(keys))
    send(fd, T_KEYBOARD, bytes([mods, 0] + keys))


def mouse(fd, buttons=0, dx=0, dy=0, wheel=0, pan=0):
    send(fd, T_MOUSE, struct.pack("<BhhbB", buttons, dx, dy, wheel, pan & 0xFF))


def read_status(fd, timeout=1.0):
    end = time.time() + timeout
    buf = b""
    while time.time() < end:
        try:
            buf += os.read(fd, 256)
        except BlockingIOError:
            pass
        i = buf.find(bytes([SYNC, T_STATUS]))
        if i >= 0 and len(buf) >= i + 3 and len(buf) >= i + 4 + buf[i + 2]:
            n = buf[i + 2]
            st = {"connected": bool(buf[i + 3]), "fw_version": buf[i + 4]}
            if n >= 4:
                st["interval_ms"] = (buf[i + 5] | buf[i + 6] << 8) * 1.25
            if n >= 5:
                st["dropped"] = buf[i + 7]
            if n >= 7:
                st["last_disconnect"] = hex(buf[i + 8])
                st["auth"] = {0: "none", 1: "encrypted", 2: "FAILED"}.get(buf[i + 9], buf[i + 9])
            if n >= 8:
                caps = buf[i + 10]
                st["host_touchpad"] = (("caps " if caps & 1 else "") + ("blob" if caps & 2 else "")).strip() or "no"
            if n >= 10:
                st["phy"] = f"{buf[i + 11]}M"
                st["peak_queue"] = buf[i + 12]
            return st
        time.sleep(0.02)
    return None


# ASCII -> (HID usage, needs shift), US layout
def ascii_to_hid(ch):
    if "a" <= ch <= "z":
        return 0x04 + ord(ch) - ord("a"), False
    if "A" <= ch <= "Z":
        return 0x04 + ord(ch) - ord("A"), True
    if "1" <= ch <= "9":
        return 0x1E + ord(ch) - ord("1"), False
    table = {
        "0": (0x27, False), " ": (0x2C, False), "\n": (0x28, False),
        "-": (0x2D, False), "_": (0x2D, True), "=": (0x2E, False), "+": (0x2E, True),
        "[": (0x2F, False), "{": (0x2F, True), "]": (0x30, False), "}": (0x30, True),
        "\\": (0x31, False), "|": (0x31, True), ";": (0x33, False), ":": (0x33, True),
        "'": (0x34, False), '"': (0x34, True), "`": (0x35, False), "~": (0x35, True),
        ",": (0x36, False), "<": (0x36, True), ".": (0x37, False), ">": (0x37, True),
        "/": (0x38, False), "?": (0x38, True), "!": (0x1E, True), "@": (0x1F, True),
        "#": (0x20, True), "$": (0x21, True), "%": (0x22, True), "^": (0x23, True),
        "&": (0x24, True), "*": (0x25, True), "(": (0x26, True), ")": (0x27, True),
    }
    return table.get(ch, (None, False))


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    cmd = sys.argv[1]
    fd = open_port(find_port())
    try:
        send(fd, T_PING)
        st = read_status(fd)
        if st is None:
            sys.exit("No reply from ESP32 (is the cursor_bridge firmware flashed?)")
        print(f"ESP32 firmware v{st['fw_version']}, tablet "
              f"{'connected' if st['connected'] else 'NOT connected'}"
              + (f", BLE interval {st['interval_ms']} ms" if "interval_ms" in st else "")
              + (f", dropped {st['dropped']}" if "dropped" in st else "")
              + (f", last disconnect {st['last_disconnect']}, auth {st['auth']}" if "auth" in st else "")
              + (f", host read touchpad: {st['host_touchpad']}" if "host_touchpad" in st else "")
              + (f", PHY {st['phy']}, peak queue {st['peak_queue']}" if "phy" in st else ""))
        if cmd == "status":
            return
        if not st["connected"]:
            sys.exit("Pair the tablet first (Bluetooth > 'Cursor Bridge').")

        if cmd == "square":
            for dx, dy in [(10, 0), (0, 10), (-10, 0), (0, -10)]:
                for _ in range(40):
                    mouse(fd, dx=dx, dy=dy)
                    time.sleep(0.008)
        elif cmd == "click":
            mouse(fd, buttons=1)
            time.sleep(0.05)
            mouse(fd, buttons=0)
        elif cmd == "type":
            for ch in " ".join(sys.argv[2:]):
                usage, shift = ascii_to_hid(ch)
                if usage is None:
                    continue
                keyboard(fd, MOD_LSHIFT if shift else 0, [usage])
                time.sleep(0.015)
                keyboard(fd)
                time.sleep(0.015)
        elif cmd == "scroll":
            n = int(sys.argv[2]) if len(sys.argv) > 2 else -3
            step = 1 if n > 0 else -1
            for _ in range(abs(n)):
                mouse(fd, wheel=step)
                time.sleep(0.05)
        elif cmd == "home":
            keyboard(fd, MOD_LGUI, [0x28])
            time.sleep(0.05)
            keyboard(fd)
        else:
            sys.exit(f"unknown command: {cmd}")
        time.sleep(0.05)
        send(fd, T_RELEASE)
    finally:
        os.close(fd)


if __name__ == "__main__":
    main()
