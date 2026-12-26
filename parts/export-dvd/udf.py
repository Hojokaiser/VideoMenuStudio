"""Writes the file system of a DVD-Video disc: UDF 1.02 for players, ISO 9660 for old computers."""
import binascii
import struct
import time

SEC = 2048
PART = 257               # first sector that UDF addresses count from


def pad(b, n=SEC):
    return b + bytes(-len(b) % n)


def dstr(s, n):
    b = b"\x08" + s.encode("latin-1", "replace")[:n - 2]
    return b.ljust(n - 1, b"\0") + bytes([len(b)])


def regid(s, tail=b""):
    return b"\0" + s.ljust(23, b"\0") + tail.ljust(8, b"\0")


def tagged(kind, loc, body):
    head = struct.pack("<HHBBHHHI", kind, 2, 0, 0, 0, binascii.crc_hqx(body, 0), len(body), loc)
    return head[:4] + bytes([sum(head) & 255]) + head[5:] + body


def stamp(t):
    g = time.gmtime(t)
    return struct.pack("<HhBBBBBBBB", 0x1000, g.tm_year, g.tm_mon, g.tm_mday, g.tm_hour, g.tm_min, g.tm_sec, 0, 0, 0)


CS = b"\0" + b"OSTA Compressed Unicode".ljust(63, b"\0")
DOMAIN = regid(b"*OSTA UDF Compliant", b"\x02\x01\x00")
MAKER = regid(b"*VideoMenuStudio")


def reserve(files):
    """Sectors needed at the start of the disc for this many files."""
    return PART + 24 + files + 3 * (files * 64 // SEC + 1)


def write(f, name, files, total, now=None):
    """files: [(name, first sector, bytes)] in VIDEO_TS. total: sectors of data so far. Returns all sectors."""
    now = now or time.time()
    ts = stamp(now)
    name = "".join(c if c.isascii() and c.isalnum() else "_" for c in name.upper())[:30] or "DVD"
    last = -(-(total + 1) // 16) * 16 - 1         # the final sector holds the second anchor
    put = {}
    # ---- UDF volume descriptors
    vol = {}

    def volume(at):
        return [tagged(1, at, struct.pack("<II", 0, 0) + dstr(name, 32) + struct.pack("<HHHHII", 1, 1, 2, 2, 1, 1)
                       + dstr("%08X" % (int(now) & 0xFFFFFFFF) + name, 128) + CS + CS + bytes(16) + bytes(32)
                       + ts + MAKER + bytes(64) + struct.pack("<IH", 0, 0) + bytes(22)),
                tagged(4, at + 1, struct.pack("<I", 1) + regid(b"*UDF LV Info", b"\x02\x01") + CS + dstr(name, 128)
                       + bytes(108) + MAKER + bytes(128)),
                tagged(5, at + 2, struct.pack("<IHH", 2, 1, 0) + b"\x02" + b"+NSR02".ljust(23, b"\0")[:23] + bytes(8)
                       + bytes(128) + struct.pack("<III", 1, PART, last - PART) + MAKER + bytes(128 + 156)),
                tagged(6, at + 3, struct.pack("<I", 3) + CS + dstr(name, 128) + struct.pack("<I", SEC) + DOMAIN
                       + struct.pack("<IIHBB", 2 * SEC, 0, 0, 0, 0).ljust(16, b"\0") + struct.pack("<II", 6, 1) + MAKER
                       + bytes(128) + struct.pack("<II", SEC, 64) + struct.pack("<BBHH", 1, 6, 1, 0)),
                tagged(7, at + 4, struct.pack("<II", 4, 0)), tagged(8, at + 5, bytes(496))]
    for at in (32, 48):
        for i, d in enumerate(volume(at)):
            put[at + i] = d
    anchor = lambda loc: tagged(2, loc, struct.pack("<IIII", 16 * SEC, 32, 16 * SEC, 48) + bytes(480))
    put[256], put[last] = anchor(256), anchor(last)
    # ---- UDF files. Sectors here count from PART.
    nfiles = len(files)
    fids = [(b"", 2, 10)] + [(b"\x08" + n.encode(), None, 0) for n, _, _ in files]

    def fid(ident, icb, flags, loc, uid):
        d = struct.pack("<HBB", 1, flags, len(ident)) + struct.pack("<IIH", SEC, icb, 0) + struct.pack("<HI", 0, uid) \
            + struct.pack("<H", 0) + ident
        d += bytes(-(len(d) + 16) % 4)
        return tagged(257, loc, d)

    def entry(loc, uid, is_dir, size, extents, links):
        ads = b"".join(struct.pack("<II", n, at) for n, at in extents)
        icb = struct.pack("<IHHHBBIHH", 0, 4, 0, 1, 0, 4 if is_dir else 5, 0, 0, 0)
        blocks = sum(-(-n // SEC) for n, _ in extents)
        return tagged(261, loc, icb + struct.pack("<IIIHBBI", 0xFFFFFFFF, 0xFFFFFFFF, 0x14A5 if is_dir else 0x1084, links, 0, 0, 0)
                      + struct.pack("<QQ", size, blocks) + ts * 3 + struct.pack("<I", 1) + bytes(16) + MAKER
                      + struct.pack("<QII", uid, 0, len(ads)) + ads)
    ndir = files and sum(-(-(38 + 1 + len(n)) // 4) * 4 for n, _, _ in files) + 40
    vsec = -(-ndir // SEC)
    # 0 file set, 1 its end, 2 root, 3 root's names, 4 VIDEO_TS, 5 AUDIO_TS, 6 AUDIO_TS's names, 7.. VIDEO_TS's names
    first = 7 + vsec
    put[PART] = tagged(256, 0, ts + struct.pack("<HHIIII", 3, 3, 1, 1, 0, 0) + CS + dstr(name, 128) + CS
                       + dstr(name, 32) + bytes(64) + struct.pack("<IIH", SEC, 2, 0) + bytes(6) + DOMAIN
                       + bytes(16 + 48))
    put[PART + 1] = tagged(8, 1, bytes(496))
    root = fid(b"", 2, 10, 3, 0) + fid(b"\x08AUDIO_TS", 5, 2, 3, 17) + fid(b"\x08VIDEO_TS", 4, 2, 3, 16)
    put[PART + 2] = entry(2, 0, True, len(root), [(len(root), 3)], 3)
    put[PART + 3] = root
    names, at = fid(b"", 2, 10, 7, 0), 0
    for i, (n, _, _) in enumerate(files):
        names += fid(b"\x08" + n.encode(), first + i, 0, 7 + len(names) // SEC, 18 + i)
    put[PART + 4] = entry(4, 16, True, len(names), [(len(names), 7)], 1)
    empty = fid(b"", 2, 10, 6, 0)
    put[PART + 5] = entry(5, 17, True, len(empty), [(len(empty), 6)], 1)
    put[PART + 6] = empty
    put[PART + 7] = names
    for i, (n, start, size) in enumerate(files):
        put[PART + first + i] = entry(first + i, 18 + i, False, size, [(size, start - PART)], 1)
    put[64] = tagged(9, 64, ts + struct.pack("<I", 1) + bytes(8) + struct.pack("<Q", 18 + nfiles) + bytes(24)
                     + struct.pack("<II", 1, 46) + struct.pack("<II", 0, last - PART) + MAKER
                     + struct.pack("<IIHHH", nfiles, 3, 0x102, 0x102, 0x102))
    put[65] = tagged(8, 65, bytes(496))
    # ---- ISO 9660
    both = lambda n: struct.pack("<I", n) + struct.pack(">I", n)
    both2 = lambda n: struct.pack("<H", n) + struct.pack(">H", n)
    g = time.gmtime(now)
    when = bytes([g.tm_year - 1900, g.tm_mon, g.tm_mday, g.tm_hour, g.tm_min, g.tm_sec, 0])

    def record(ident, at, size, is_dir):
        d = b"\0" + both(at) + both(size) + when + bytes([2 if is_dir else 0, 0, 0]) + both2(1) + bytes([len(ident)]) + ident
        d += bytes((len(d) + 1) % 2)
        return bytes([len(d) + 1]) + d
    iso = PART + first + nfiles                 # path tables, root, AUDIO_TS, VIDEO_TS
    v = b""
    todo = [(n.encode() + b";1", s, z) for n, s, z in sorted(files)]
    vlen = SEC
    used = 68
    for n, s, z in todo:
        r = len(record(n, s, z, False))
        if used % SEC + r > SEC:
            used += -used % SEC
        used += r
    vlen = used + -used % SEC
    dirs = [(b"\0", iso + 2, SEC, iso + 2), (b"AUDIO_TS", iso + 3, SEC, iso + 2), (b"VIDEO_TS", iso + 4, vlen, iso + 2)]
    selfs = lambda i: record(b"\0", dirs[i][1], dirs[i][2], True) + record(b"\1", iso + 2, SEC, True)
    v = selfs(2)
    for n, s, z in todo:
        r = record(n, s, z, False)
        if len(v) % SEC + len(r) > SEC:
            v = pad(v)
        v += r
    put[iso + 2] = selfs(0) + b"".join(record(n, a, z, True) for n, a, z, _ in dirs[1:])
    put[iso + 3], put[iso + 4] = selfs(1), v
    table = lambda e: b"".join(struct.pack(e + "BBIH", len(n), 0, a, 1) + n + bytes(len(n) % 2) for n, a, _, _ in dirs)
    put[iso], put[iso + 1] = table("<"), table(">")
    text = lambda s, n: s.encode()[:n].ljust(n)
    date = time.strftime("%Y%m%d%H%M%S00", g).encode() + b"\0"
    none = b"0" * 16 + b"\0"
    put[16] = (b"\1CD001\1\0" + text("", 32) + text(name, 32) + bytes(8) + both(last + 1) + bytes(32) + both2(1) + both2(1)
               + both2(SEC) + both(len(table("<"))) + struct.pack("<II", iso, 0) + struct.pack(">II", iso + 1, 0)
               + record(b"\0", iso + 2, SEC, True) + text("", 128 * 2) + text("", 128) + text("VIDEO MENU STUDIO", 128)
               + text("", 37 * 3) + date + date + none + none + b"\1\0")
    put[17] = b"\xffCD001\1"
    for i, k in enumerate((b"BEA01", b"NSR02", b"TEA01")):
        put[18 + i] = b"\0" + k + b"\1"
    assert iso + 4 + vlen // SEC <= min([s for _, s, _ in files] + [last]), "file list is too long"
    f.seek(last * SEC)
    f.truncate((last + 1) * SEC)
    for at, d in put.items():
        f.seek(at * SEC)
        f.write(pad(d))
    return last + 1
