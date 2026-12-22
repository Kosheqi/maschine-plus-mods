#!/usr/bin/env python3
"""The ARTURIA button of the Maschine's rename screen (Shared/Pages/Dialogs/TextInputPage.lua) runs this on the
Maschine+: it reads the sound the MiniFreak on the Maschine's USB host port plays right now, unsaved tweaks included,
and turns it into a MiniFreak V sound for the Ableton export. Read-only on the synth.

    python3 minifreak_capture.py capture <folder>   writes <folder>/state.bin (MiniFreak V plug-in state, as Live
                                                    keeps it), preset.mnfx (MiniFreak V preset) and raw.bin (the
                                                    synth's bytes); prints "OK<TAB><preset name>" or "ERROR<TAB><why>"
    python3 minifreak_capture.py read current 12    prints "PRESET <current|slot> <hex>" lines (diagnostics)

Uses only the MiniFreak's vendor interface (0, bulk OUT 0x04 / IN 0x83), so its MIDI interface stays with Maschine.
Protocol: Arturia "Collage" frames (type byte, 3-byte little-endian length, channel byte, protobuf message + 0x38),
as documented by the MIT-licensed "freakout" project (github.com/kmorrill/freakout). Only resource *retrieve*
requests are sent: nothing is ever stored, removed or restarted on the synth.
"""
import ctypes
import fcntl
import glob
import os
import sys
import time

VENDOR, PRODUCT = "1c75", "0602"
IFACE, EP_OUT, EP_IN = 0, 0x04, 0x83
LOCATION_PRESET = 3


def find():
    for d in glob.glob("/sys/bus/usb/devices/*"):
        try:
            if open(d + "/idVendor").read().strip() == VENDOR and open(d + "/idProduct").read().strip() == PRODUCT:
                return "/dev/bus/usb/%03d/%03d" % (int(open(d + "/busnum").read()), int(open(d + "/devnum").read()))
        except OSError:
            pass
    return None


# ---- usbfs ----------------------------------------------------------------------------------------------------------

class _Bulk(ctypes.Structure):
    _fields_ = [("ep", ctypes.c_uint), ("len", ctypes.c_uint), ("timeout", ctypes.c_uint), ("data", ctypes.c_void_p)]


USBDEVFS_BULK = 0xC0185502 if ctypes.sizeof(ctypes.c_void_p) == 8 else 0xC0105502
USBDEVFS_CLAIMINTERFACE = 0x8004550F
USBDEVFS_RELEASEINTERFACE = 0x80045510


class Device:
    def __init__(self, path):
        self.fd = os.open(path, os.O_RDWR)
        try:
            fcntl.ioctl(self.fd, USBDEVFS_CLAIMINTERFACE, ctypes.c_uint(IFACE))
        except OSError:
            os.close(self.fd)
            raise

    def close(self):
        try:
            fcntl.ioctl(self.fd, USBDEVFS_RELEASEINTERFACE, ctypes.c_uint(IFACE))
        finally:
            os.close(self.fd)

    def read(self, timeout_ms=200, size=1024):
        buf = ctypes.create_string_buffer(size)
        try:
            n = fcntl.ioctl(self.fd, USBDEVFS_BULK, _Bulk(EP_IN, size, timeout_ms, ctypes.cast(buf, ctypes.c_void_p).value))
        except OSError as e:
            if e.errno == 110:  # timeout: nothing to read
                return b""
            raise
        return buf.raw[:n]

    def write(self, data, timeout_ms=1000):
        buf = ctypes.create_string_buffer(bytes(data), len(data))
        return fcntl.ioctl(self.fd, USBDEVFS_BULK, _Bulk(EP_OUT, len(data), timeout_ms, ctypes.cast(buf, ctypes.c_void_p).value))


# ---- protobuf, by hand (only the few Collage messages needed) --------------------------------------------------------

def _varint(v):
    out = bytearray()
    while True:
        b, v = v & 0x7F, v >> 7
        out.append(b | (0x80 if v else 0))
        if not v:
            return bytes(out)


def _field(n, payload):
    return _varint(n << 3 | 2) + _varint(len(payload)) + payload


def _int(n, v):
    return _varint(n << 3) + _varint(v)


def _parse(b):
    """protobuf message -> {field: [values]}"""
    i, out = 0, {}

    def varint():
        nonlocal i
        v = s = 0
        while True:
            c = b[i]
            i += 1
            v |= (c & 0x7F) << s
            s += 7
            if c < 0x80:
                return v
    while i < len(b):
        key = varint()
        f, t = key >> 3, key & 7
        if t == 0:
            v = varint()
        elif t == 2:
            n = varint()
            v = b[i:i + n]
            i += n
        elif t == 5:
            v = b[i:i + 4]
            i += 4
        elif t == 1:
            v = b[i:i + 8]
            i += 8
        else:
            raise ValueError("wire type %d" % t)
        out.setdefault(f, []).append(v)
    return out


def _frame(top):
    payload = top + b"\x38"
    return b"\x11" + len(payload).to_bytes(3, "little") + b"\x00" + payload


# Top.data(4).request(1).parameter_subscribe(10).ids(1).mask(2) = all: the official client's warm-up
SUBSCRIBE = _frame(_field(4, _field(1, _field(10, _field(1, _int(2, 0xFFFFFFFF))))))


def _retrieve(name, msg_id=1, chunk=211):
    # Top.message_id(1), Top.control(3).resource(2).request(1).retrieve(12){name 1, location 2, size 4, options 5 = FAST}
    r = _field(1, name) + _int(2, LOCATION_PRESET) + _int(4, chunk) + _int(5, 1)
    return _frame(_int(1, msg_id) + _field(3, _field(2, _field(1, _field(12, r)))))


def read_resource(name, timeout=10):
    dev = Device(find())
    buf, chunks, state = bytearray(), {}, {"total": 0, "flow": 0x80}

    def receive(ms=200):
        data = dev.read(ms)
        if not data:
            return
        buf.extend(data)
        while len(buf) >= 5:
            if buf[0] not in (0x10, 0x11, 0x12, 0x13):
                raise RuntimeError("lost the frame boundaries (0x%02x)" % buf[0])
            n = int.from_bytes(buf[1:4], "little")
            if len(buf) < 5 + n:
                break
            fr = bytes(buf[:5 + n])
            del buf[:5 + n]
            if fr[0] == 0x12:  # flow control
                state["flow"] = 0xC0 if fr[4] & 0x40 else 0x80
                continue
            if fr[0] != 0x10:
                continue
            body = fr[5:-1] if fr.endswith(b"\x38") else fr[5:]
            try:
                resp = _parse(_parse(_parse(_parse(body)[3][0])[2][0])[2][0])  # control.resource.response
                ret = _parse(resp[12][0])
            except (KeyError, IndexError, ValueError):
                continue
            chunks[ret.get(2, [0])[0]] = ret.get(1, [b""])[0]
            state["total"] = max(state["total"], ret.get(3, [0])[0])

    def send(raw):
        dev.write(raw)
        receive()

    def poll():
        send(bytes((0x12, 0, 0, 0, state["flow"])))

    try:
        for _ in range(12):
            poll()
        send(SUBSCRIBE)
        for _ in range(12):
            poll()
        send(_retrieve(name))
        end = time.time() + timeout
        while time.time() < end:
            if state["total"] and sum(map(len, chunks.values())) >= state["total"]:
                break
            poll()
    finally:
        dev.close()
    total = state["total"]
    if not total:
        raise RuntimeError("the MiniFreak returned nothing")
    data = bytearray(total)
    got = 0
    for off, c in chunks.items():
        c = c[:total - off]
        data[off:off + len(c)] = c
        got += len(c)
    if got < total:
        raise RuntimeError("incomplete: %d of %d bytes" % (got, total))
    return bytes(data)


HERE = os.path.dirname(os.path.abspath(__file__))


def capture(folder):
    if not find():
        return "ERROR\tNo MiniFreak on the Maschine's USB port"
    try:
        raw = read_resource(b"\xff\xff")
    except Exception as e:  # noqa: BLE001 - shown on the Maschine's screen
        return "ERROR\tReading the MiniFreak failed: %s" % str(e).replace("\n", " ")
    sys.path.insert(0, HERE)
    import minifreak_hardware as hw
    try:
        preset = hw.to_mnfx(raw)
        with open(os.path.join(HERE, "templates", "buffer_minifreak.hex")) as f:
            template = bytes.fromhex("".join(f.read().split()))
        state = hw.build_state(template, preset)
    except Exception as e:  # noqa: BLE001
        return "ERROR\tConverting the sound failed: %s" % str(e).replace("\n", " ")
    os.makedirs(folder, exist_ok=True)
    for name, data in (("raw.bin", raw), ("preset.mnfx", preset), ("state.bin", state)):
        with open(os.path.join(folder, name), "wb") as f:
            f.write(data)
    return "OK\t%s" % (hw.name_of(raw) or "MiniFreak")


def main(args):
    if args[:1] == ["capture"] and len(args) == 2:
        print(capture(args[1]))
        return 0
    if args[:1] == ["read"]:
        args = args[1:]
    if not find():
        return 0  # no MiniFreak on the Maschine's USB
    for a in args:
        name = b"\xff\xff" if a == "current" else (int(a) - 1).to_bytes(2, "little")
        try:
            print("PRESET %s %s" % (a, read_resource(name).hex()))
        except Exception as e:  # report and go on with the next one
            print("FAILED %s %s" % (a, str(e).replace("\n", " ")))
        sys.stdout.flush()
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
