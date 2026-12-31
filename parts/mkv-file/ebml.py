"""Small EBML / Matroska reader and writer: just what menu building needs."""
import struct

ID = dict(
    EBML=0x1A45DFA3, Segment=0x18538067, SeekHead=0x114D9B74, Seek=0x4DBB,
    SeekID=0x53AB, SeekPosition=0x53AC, Void=0xEC, CRC=0xBF, Info=0x1549A966,
    SegmentUID=0x73A4, Duration=0x4489, TimestampScale=0x2AD7B1, Title=0x7BA9,
    MuxingApp=0x4D80, WritingApp=0x5741, Tracks=0x1654AE6B, TrackEntry=0xAE,
    TrackNumber=0xD7, TrackUID=0x73C5, TrackType=0x83, CodecID=0x86,
    FlagLacing=0x9C, Cluster=0x1F43B675, Timestamp=0xE7, Position=0xA7,
    SimpleBlock=0xA3, BlockGroup=0xA0, Block=0xA1, BlockDuration=0x9B, ReferenceBlock=0xFB,
    Cues=0x1C53BB6B, CuePoint=0xBB, CueTime=0xB3, CueTrackPositions=0xB7,
    CueTrack=0xF7, CueClusterPosition=0xF1, Chapters=0x1043A770,
    EditionEntry=0x45B9, EditionUID=0x45BC, EditionFlagDefault=0x45DB,
    EditionFlagHidden=0x45BD, EditionFlagOrdered=0x45DD, ChapterAtom=0xB6,
    ChapterUID=0x73C4, ChapterTimeStart=0x91, ChapterTimeEnd=0x92,
    ChapterFlagHidden=0x98, ChapterFlagEnabled=0x4598,
    ChapterSegmentUID=0x6E67, ChapterDisplay=0x80, ChapString=0x85,
    ChapLanguage=0x437C, ChapProcess=0x6944, ChapProcessCodecID=0x6955,
    ChapProcessPrivate=0x450D, ChapProcessCommand=0x6911,
    ChapProcessTime=0x6922, ChapProcessData=0x6933, Tags=0x1254C367,
    Attachments=0x1941A469, AttachedFile=0x61A7, FileName=0x466E,
    FileMimeType=0x4660, FileData=0x465C, FileUID=0x46AE,
)


class MatroskaError(Exception):
    pass


# ---------------------------------------------------------------- writing
def enc_id(i):
    return i.to_bytes((i.bit_length() + 7) // 8, "big")


def enc_size(n, width=None):
    if width is None:
        width = 1
        while n >= (1 << (7 * width)) - 1:
            width += 1
    return ((1 << (7 * width)) | n).to_bytes(width, "big")


def el(name, *payload):
    """Element from bytes / str / int / list-of-bytes payloads."""
    parts = []
    for p in payload:
        if isinstance(p, str):
            p = p.encode()
        elif isinstance(p, int):
            p = p.to_bytes(max(1, (p.bit_length() + 7) // 8), "big")
        elif isinstance(p, (list, tuple)):
            p = b"".join(p)
        parts.append(p)
    out = b"".join(parts)
    return enc_id(ID[name] if isinstance(name, str) else name) + enc_size(len(out)) + out


def uint8(name, v):
    """Unsigned int stored with a fixed 8 byte width."""
    return el(name, struct.pack(">Q", v))


# ---------------------------------------------------------------- reading
def read_header(f, end):
    """-> (id, data_start, size or None when unknown) or None at `end`."""
    pos = f.tell()
    if pos >= end:
        return None
    raw = f.read(12)
    if len(raw) < 2 or raw[0] == 0:
        raise MatroskaError(f"damaged file near byte {pos}")
    il = 9 - raw[0].bit_length()
    if il > 4 or il >= len(raw) or raw[il] == 0:
        raise MatroskaError(f"damaged file near byte {pos}")
    eid = int.from_bytes(raw[:il], "big")
    sl = 9 - raw[il].bit_length()
    if il + sl > len(raw):
        raise MatroskaError(f"damaged file near byte {pos}")
    val = int.from_bytes(raw[il:il + sl], "big") & ((1 << (7 * sl)) - 1)
    size = None if val == (1 << (7 * sl)) - 1 else val
    return eid, pos + il + sl, size


def children(buf):
    """Yield (id, payload, raw_bytes) of the elements in a bytes object."""
    p, n = 0, len(buf)
    while p < n:
        il = 9 - buf[p].bit_length() if buf[p] else 9
        if il > 4 or p + il >= n or not buf[p + il]:
            raise MatroskaError("damaged Matroska element")
        eid = int.from_bytes(buf[p:p + il], "big")
        sl = 9 - buf[p + il].bit_length()
        size = int.from_bytes(buf[p + il:p + il + sl], "big") & ((1 << (7 * sl)) - 1)
        d = p + il + sl
        if d + size > n:
            raise MatroskaError("damaged Matroska element")
        yield eid, buf[d:d + size], buf[p:d + size]
        p = d + size


def find(buf, name):
    for eid, data, _ in children(buf):
        if eid == ID[name]:
            return data
    return None


def uint(b):
    return int.from_bytes(b, "big")


def flt(b):
    return struct.unpack(">f" if len(b) == 4 else ">d", b)[0] if b else 0.0


class Segment:
    """Layout of one Segment. Clusters are only located, never loaded."""

    def __init__(self, f, start, size):
        self.data_start, self.size, self.end = start, size, start + size
        self.meta = {}       # id -> payload of the first such element
        self.clusters = []   # (absolute offset, total length)
        f.seek(start)
        while True:
            pos = f.tell()
            h = read_header(f, self.end)
            if h is None:
                break
            eid, d, sz = h
            if sz is None:
                raise MatroskaError("unknown-size cluster")
            if d + sz > self.end:
                raise MatroskaError("file is cut short")
            if eid == ID["Cluster"]:
                self.clusters.append((pos, d + sz - pos))
            elif eid not in (ID["Void"], ID["CRC"], ID["SeekHead"]):
                f.seek(d)
                data = f.read(sz)
                if eid in self.meta and eid == ID["Tags"]:
                    self.meta[eid] += data
                else:
                    self.meta.setdefault(eid, data)
            f.seek(d + sz)

    def get(self, name):
        return self.meta.get(ID[name])

    @property
    def scale(self):
        v = find(self.get("Info") or b"", "TimestampScale")
        return uint(v) if v else 1000000

    @property
    def duration_ns(self):
        v = find(self.get("Info") or b"", "Duration")
        return int(flt(v) * self.scale) if v else 0

    @property
    def uid(self):
        return find(self.get("Info") or b"", "SegmentUID")


def open_segments(path):
    """-> (EBML header payload, [Segment, ...])"""
    import os
    total = os.path.getsize(path)
    with open(path, "rb") as f:
        h = read_header(f, total)
        if not h or h[0] != ID["EBML"] or h[2] is None:
            raise MatroskaError("not a Matroska file")
        f.seek(h[1])
        head = f.read(h[2])
        segs = []
        while True:
            h = read_header(f, total)
            if h is None:
                break
            eid, d, sz = h
            if eid == ID["Segment"]:
                if sz is None:
                    raise MatroskaError("unknown-size segment")
                segs.append(Segment(f, d, sz))
            elif sz is None:
                raise MatroskaError("damaged file")
            f.seek(d + sz)
    if not segs:
        raise MatroskaError("no Matroska segment found")
    return head, segs


def blocks(path):
    """Yield (track, time_ms, keyframe, frame) from a small, unlaced file."""
    _, segs = open_segments(path)
    with open(path, "rb") as f:
        for off, ln in segs[0].clusters:
            f.seek(off)
            raw = f.read(ln)
            _, body, _ = next(children(raw))
            base = 0
            for eid, data, _ in children(body):
                if eid == ID["Timestamp"]:
                    base = uint(data)
                    continue
                key = None
                if eid == ID["BlockGroup"]:
                    key = find(data, "ReferenceBlock") is None
                    data = find(data, "Block")
                elif eid != ID["SimpleBlock"]:
                    continue
                w = 9 - data[0].bit_length()
                tr = uint(data[:w]) & ((1 << (7 * w)) - 1)
                rel, flags = struct.unpack(">hB", data[w:w + 3])
                if flags & 0x06:
                    raise MatroskaError("unexpected laced block")
                yield tr, base + rel, bool(flags & 0x80) if key is None else key, data[w + 3:]
