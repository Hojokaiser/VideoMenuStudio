"""Reads what is on a DVD-Video disc, and follows its commands the way a player does.

Disc gives the files of an ISO image, a disc drive or a folder. Dvd holds the tables of its IFO files.
Machine runs the small programs behind buttons, pages and videos until something is shown.
"""
import os
import struct

SEC = 2048


class DvdError(Exception):
    pass


def u16(b, o):
    return b[o] << 8 | b[o + 1]


def u32(b, o):
    return int.from_bytes(b[o:o + 4], "big")


# ---------------------------------------------------------------- files
class Disc:
    def __init__(self, path):
        self.files, self.label, self.image = {}, "", None      # NAME: [(file or None, first byte, bytes)]
        if os.path.isfile(path) and path.upper().endswith((".IFO", ".VOB", ".BUP")):
            path = os.path.dirname(path)
        if os.path.isdir(path):
            inner = next((os.path.join(path, n) for n in os.listdir(path) if n.upper() == "VIDEO_TS"), path)
            for n in os.listdir(inner):
                f = os.path.join(inner, n)
                if os.path.isfile(f):
                    self.files[n.upper()] = (f, 0, os.path.getsize(f))
            whole = os.path.dirname(os.path.abspath(inner)) if inner != path or os.path.basename(os.path.abspath(path)).upper() == "VIDEO_TS" else path
            self.label = os.path.basename(os.path.abspath(whole))
        else:
            self.image = path
            with open(path, "rb") as f:
                self.listing(f)
        if "VIDEO_TS.IFO" not in self.files:
            raise DvdError("This is not a video DVD: it has no VIDEO_TS.IFO file.")
        self.open_files = {}

    def listing(self, f):
        def records(at, size):
            f.seek(at * SEC)
            b, o = f.read(min(size, 1 << 20)), 0
            while o < len(b):
                n = b[o]
                if not n:                               # records do not cross sectors
                    o = (o // SEC + 1) * SEC
                    continue
                if n < 34 or o + n > len(b):
                    return
                name = b[o + 33:o + 33 + b[o + 32]].split(b";")[0].decode("latin-1").upper()
                yield name.rstrip("."), int.from_bytes(b[o + 2:o + 6], "little"), int.from_bytes(b[o + 10:o + 14], "little"), b[o + 25] & 2
                o += n
        f.seek(16 * SEC)
        head = f.read(SEC)
        if head[1:6] != b"CD001":
            raise DvdError("This file is not a DVD image that the app can read.")
        self.label = head[40:72].decode("latin-1").strip(" \0")
        top = next((r for r in records(int.from_bytes(head[158:162], "little"), int.from_bytes(head[166:170], "little"))
                    if r[0] == "VIDEO_TS" and r[3]), None)
        for name, at, size, folder in records(top[1], top[2]) if top else ():
            if not folder:
                self.files[name] = (self.image, at * SEC, size)

    def size(self, name):
        return self.files[name][2] if name in self.files else 0

    def read(self, name, at, count):
        """count bytes from byte at; fewer at the end of the file."""
        if name not in self.files:
            return b""
        path, start, size = self.files[name]
        if path not in self.open_files:
            self.open_files[path] = open(path, "rb")
        f = self.open_files[path]
        f.seek(start + at)
        return f.read(max(0, min(count, size - at)))

    def whole(self, name):
        return self.read(name, 0, min(self.size(name), 32 << 20))


class Area:
    """The video sectors of the main menu, of a title set's menus (0), or of its videos (1 to 9)."""

    def __init__(self, disc, names):
        self.disc, self.parts, n = disc, [], 0
        for x in names:
            s = disc.size(x) // SEC
            if not s:
                break
            self.parts.append((n, s, x))
            n += s
        self.sectors = n

    def read(self, at, count):
        out = b""
        for first, n, name in self.parts:
            if count and first <= at < first + n:
                k = min(count, first + n - at)
                out += self.disc.read(name, (at - first) * SEC, k * SEC)
                at, count = at + k, count - k
        return out

    def chunks(self, first, last):
        while first <= last:
            b = self.read(first, min(1024, last - first + 1))
            if not b:
                return
            for o in range(0, len(b) - SEC + 1, SEC):
                yield first + o // SEC, b[o:o + SEC]
            first += len(b) // SEC


def seconds(b):
    """A DVD time: hours, minutes, seconds, pictures."""
    bcd = lambda v: (v >> 4) * 10 + (v & 15)
    return bcd(b[0]) * 3600 + bcd(b[1]) * 60 + bcd(b[2]) + bcd(b[3] & 0x3F) / (30 if b[3] >> 6 == 3 else 25)


# ---------------------------------------------------------------- tables
class Cell:
    __slots__ = ("flags", "still", "cmd", "time", "first", "last", "vob", "id")


class Pgc:
    """A program chain: a page of the menu or a video, with what runs before and after it."""

    def __init__(self, b, o, entry=0):
        self.entry = entry
        programs, cells = b[o + 2], b[o + 3]
        self.time = seconds(b[o + 4:o + 8])
        self.audio = [b[o + 12 + 2 * i] for i in range(8)]
        self.subs = [b[o + 28 + 4 * i:o + 32 + 4 * i] for i in range(32)]
        self.next, self.prev, self.up = (u16(b, o + k) for k in (156, 158, 160))
        self.still = b[o + 162]
        self.palette = []
        for i in range(16):
            y, cr, cb = b[o + 165 + 4 * i:o + 168 + 4 * i]
            y = 1.164 * (y - 16)
            rgb = y + 1.596 * (cr - 128), y - 0.813 * (cr - 128) - 0.391 * (cb - 128), y + 2.018 * (cb - 128)
            self.palette.append(tuple(max(0, min(255, round(v))) for v in rgb))
        c, p, play, pos = (u16(b, o + k) for k in (228, 230, 232, 234))
        self.pre, self.post, self.cellcmd = [], [], []
        if c:
            c += o
            at = c + 8
            for n, what in zip((u16(b, c), u16(b, c + 2), u16(b, c + 4)), (self.pre, self.post, self.cellcmd)):
                what += [int.from_bytes(b[at + 8 * i:at + 8 * i + 8], "big") for i in range(n)]
                at += 8 * n
        self.programs = [x or 1 for x in b[o + p:o + p + programs]] if p else []
        self.cells = []
        for i in range(cells if play else 0):
            a, x = o + play + 24 * i, Cell()
            x.flags, x.still, x.cmd, x.time = b[a], b[a + 2], b[a + 3], seconds(b[a + 4:a + 8])
            x.first, x.last = u32(b, a + 8), u32(b, a + 20)
            x.vob, x.id = (u16(b, o + pos + 4 * i), b[o + pos + 4 * i + 3]) if pos else (0, 0)
            self.cells.append(x)

    def program_of(self, cell):
        return max([i for i, c in enumerate(self.programs, 1) if c <= cell] or [1])


def chains(b, at):
    if not at or at + 8 > len(b):
        return []
    out = []
    for i in range(u16(b, at)):
        o = at + 8 + 8 * i
        p = at + u32(b, o + 4)
        out.append(Pgc(b, p, b[o]) if p + 236 <= len(b) else None)
    return out


def menu_chains(b, sector):
    """The menus in English if there are several languages, else in the first one."""
    at = sector * SEC
    if not at or at + 8 > len(b):
        return []
    langs = [(bytes(b[at + 8 + 8 * i:at + 10 + 8 * i]), u32(b, at + 12 + 8 * i)) for i in range(u16(b, at))]
    if not langs:
        return []
    return chains(b, at + next((o for l, o in langs if l == b"en"), langs[0][1]))


class Look:
    def __init__(self, b, o):
        self.ntsc, self.wide = not b[o] >> 4 & 3, (b[o] >> 2 & 3) == 3
        self.h = 480 if self.ntsc else 576


class TitleSet:
    def __init__(self, disc, n):
        b = disc.whole(f"VTS_{n:02}_0.IFO") or disc.whole(f"VTS_{n:02}_0.BUP")
        if b[:12] != b"DVDVIDEO-VTS":
            raise DvdError(f"The file VTS_{n:02}_0.IFO is missing or damaged.")
        self.menus, self.titles = menu_chains(b, u32(b, 0xD0)), chains(b, u32(b, 0xCC) * SEC)
        self.menu_look, self.look = Look(b, 0x100), Look(b, 0x200)
        lang = lambda o: bytes(b[o + 2:o + 4]).decode("latin-1") if b[o] & 3 == 1 and b[o + 2:o + 4].isalpha() else ""
        self.audio = [(b[0x204 + 8 * i] >> 5, (bytes(b[0x206 + 8 * i:0x208 + 8 * i]).decode("latin-1") if b[0x204 + 8 * i] >> 2 & 3 == 1
                       and b[0x206 + 8 * i:0x208 + 8 * i].isalpha() else "")) for i in range(min(8, b[0x203]))]
        self.subs = [lang(0x256 + 6 * i) for i in range(min(32, b[0x255]))]
        self.chapters, at = [], u32(b, 0xC8) * SEC
        n_tt = u16(b, at) if at else 0
        starts = [u32(b, at + 8 + 4 * i) for i in range(n_tt)] + [u32(b, at + 4) + 1] if at else []
        for a, z in zip(starts, starts[1:]):
            self.chapters.append([(u16(b, at + o), u16(b, at + o + 2)) for o in range(a, z - 3, 4)])
        self.menu_area = Area(disc, [f"VTS_{n:02}_0.VOB"])
        self.area = Area(disc, [f"VTS_{n:02}_{i}.VOB" for i in range(1, 10)])


class Dvd:
    def __init__(self, path):
        self.disc = Disc(path)
        b = self.disc.whole("VIDEO_TS.IFO")
        if b[:12] != b"DVDVIDEO-VMG":
            raise DvdError("The disc's main table is damaged.")
        self.start = Pgc(b, u32(b, 0x84)) if u32(b, 0x84) else None
        self.menus, self.look = menu_chains(b, u32(b, 0xC8)), Look(b, 0x100)
        self.area = Area(self.disc, ["VIDEO_TS.VOB"])
        at = u32(b, 0xC4) * SEC
        self.titles = [(b[at + 14 + 12 * i], b[at + 15 + 12 * i]) for i in range(u16(b, at))] if at else []
        self.sets = {}
        for n in range(1, u16(b, 0x3E) + 1):
            self.sets[n] = TitleSet(self.disc, n)


# ---------------------------------------------------------------- the machine
FIRST, MAIN, SETMENU, TITLE = range(4)
STOP = ("stop",)


class State:
    def __init__(self):
        self.g = [0] * 16
        self.s = [0x656E, 15, 62, 1, 1, 1, 1, 1, 1 << 10, 0, 0, 0, 0x5553, 15, 3 << 10, 0x7CFC, 0x656E, 0, 0x656E, 0, 1, 0, 0, 0]
        self.where, self.set, self.pgc, self.back = FIRST, 0, 0, None

    def copy(self):
        c = State.__new__(State)
        c.g, c.s, c.where, c.set, c.pgc, c.back = self.g[:], self.s[:], self.where, self.set, self.pgc, self.back
        return c


class Machine:
    """land(...) answers what a player would show next: ("page", key), ("title", key, chapter) or STOP.

    key: (place, title set, program chain, cell for a page). shows(where, set, pgc, cell) tells if a cell has buttons.
    """

    def __init__(self, dvd, shows):
        self.dvd, self.shows = dvd, shows

    def table(self, st):
        if st.where == MAIN:
            return self.dvd.menus
        s = self.dvd.sets.get(st.set)
        return [] if not s else s.menus if st.where == SETMENU else s.titles

    def chain(self, st):
        if st.where == FIRST:
            return self.dvd.start
        t = self.table(st)
        return t[st.pgc - 1] if 0 < st.pgc <= len(t) else None

    # ---- one command; answers None, ("goto", line), ("break",) or a jump
    def command(self, c, st):
        bits = lambda start, count: c >> start - count + 1 & (1 << count) - 1
        reg = lambda r: st.s[r & 31] if r & 0x80 and r & 31 < 24 else st.g[r & 15]
        value = lambda now, start: bits(start, 16) if now else reg(bits(start - 8, 8))

        def test(a, b):
            op = bits(54, 3)
            return [True, bool(a & b), a == b, a != b, a >= b, a > b, a <= b, a < b][op]

        def change(r, r2, op, v):
            a = st.g[r]
            if op == 2:
                st.g[r], st.g[r2] = st.g[r2], a
            elif op:
                st.g[r] = {1: v, 3: min(65535, a + v), 4: max(0, a - v), 5: min(65535, a * v), 6: a // v if v else 65535,
                           7: a % v if v else 65535, 8: 1, 9: a & v, 10: a | v, 11: a ^ v}.get(op, a)

        def small():
            if bits(15, 6):
                st.s[8] = bits(15, 6) << 10
            return ("link", bits(4, 5)) if bits(4, 5) else None

        def link():
            op = bits(51, 4)
            if op == 1:
                return small()
            if op in (5, 6, 7) and bits(15, 6):
                st.s[8] = bits(15, 6) << 10
            return {4: ("pgc", bits(14, 15)), 5: ("ptt", bits(9, 10)), 6: ("program", bits(6, 7)), 7: ("cell", bits(7, 8))}.get(op)

        kind = bits(63, 3)
        if kind == 0:
            if test(reg(bits(39, 8)), value(bits(55, 1), 31)):
                op = bits(51, 4)
                return ("goto", bits(7, 8)) if op in (1, 3) else ("break",) if op == 2 else None
        elif kind == 1 and bits(60, 1):
            if test(reg(bits(15, 8)), reg(bits(7, 8))):
                op, to = bits(51, 4), bits(23, 2)
                if op == 1:
                    return STOP
                if op == 2:
                    return "title", bits(22, 7)
                if op == 3:
                    return "set title", bits(22, 7), 1
                if op == 5:
                    return "set title", bits(22, 7), bits(41, 10)
                if op in (6, 8):
                    if op == 8:
                        st.back = (st.set, st.pgc, max(1, st.s[7]))
                    return ("first",) if to == 0 else ("main", bits(19, 4)) if to == 1 else ("main page", bits(46, 15)) if to == 3 else \
                        ("set menu", (bits(31, 8) or st.set) if op == 6 else st.set, bits(19, 4))
        elif kind == 1:
            if test(reg(bits(39, 8)), value(bits(55, 1), 31)):
                return link()
        elif kind == 2:
            ok = test(reg(bits(15, 8)), reg(bits(7, 8)))
            if ok:
                op, now = bits(59, 4), bits(60, 1)
                if op == 1:
                    for i in (1, 2, 3):
                        s = 47 - 8 * i
                        if bits(s, 1):
                            st.s[i] = bits(s - 1, 7) if now else st.g[bits(s - 4, 4)]
                elif op == 2:
                    st.s[9], st.s[10] = value(now, 47), bits(23, 8)
                elif op == 3:
                    st.g[bits(19, 4)] = value(now, 47)
                elif op == 6:
                    st.s[8] = value(now, 31)
                return link()
        elif kind == 3:
            if test(reg(bits(47, 8)), value(bits(55, 1), 15)):
                change(bits(35, 4), bits(19, 4), bits(59, 4), value(bits(60, 1), 31))
                return link()
        elif kind in (4, 5, 6):
            set_ = lambda: change(bits(51, 4), bits(35, 4), bits(59, 4), value(bits(60, 1), 47))
            if kind == 4:
                set_()
                ok = test(st.g[bits(51, 4)], value(bits(55, 1), 31))
                return small() if ok else None
            ok = test(reg(bits(31, 8)), reg(bits(23, 8))) if bits(60, 1) else test(reg(bits(39, 8)), value(bits(55, 1), 31))
            if ok:
                set_()
            return small() if ok or kind == 6 else None
        return None

    def program(self, cmds, st):
        i, steps = 0, 0
        while i < len(cmds) and steps < 2000:
            steps += 1
            r = self.command(cmds[i], st)
            if r and r[0] == "goto":
                i = r[1] - 1
                if i < 0:
                    return None
            elif r and r[0] == "break":
                return None
            elif r:
                return r
            else:
                i += 1
        return None

    # ---- following jumps until something is shown
    def press(self, cmd, st, cell):
        """A button, or the command after a cell."""
        return self.go(self.command(cmd, st), st, cell) if cmd else STOP

    def after(self, st, cell):
        """A page or video that has come to its end, from this cell on."""
        p = self.chain(st)
        c = p.cells[cell - 1]
        if c.cmd and c.cmd <= len(p.cellcmd):
            r = self.command(p.cellcmd[c.cmd - 1], st)
            if r:
                return self.go(r, st, cell)
        return self.play(st, cell + 1)

    def finish(self, st):
        """The end of a whole video."""
        return self.play(st, len(self.chain(st).cells) + 1)

    def entry(self, table, kind):
        found = [i for i, p in enumerate(table, 1) if p and p.entry & 0x80 and p.entry & 15 == kind]
        return found[0] if found else 1 if table else 0

    def go(self, r, st, cell=0):
        self.hops = 0
        return self.jump(r, st, cell)

    def jump(self, r, st, cell):
        run = None                          # (cell to start at, whether what comes first still has to run)
        while True:
            self.hops += 1
            if self.hops > 3000 or r is None or r == STOP:
                return STOP
            p, kind = self.chain(st), r[0]
            fresh, at = True, 1
            if kind == "title":
                if not 0 < r[1] <= len(self.dvd.titles):
                    return STOP
                st.set, tt = self.dvd.titles[r[1] - 1]
                st.s[4] = r[1]
                r = ("set title", tt, 1)
                continue
            if kind == "set title":
                s = self.dvd.sets.get(st.set)
                if not s or not 0 < r[1] <= len(s.chapters) or not 0 < r[2] <= len(s.chapters[r[1] - 1]):
                    return STOP
                st.where, st.s[5], st.s[7] = TITLE, r[1], r[2]
                st.s[4] = next((i for i, t in enumerate(self.dvd.titles, 1) if t == (st.set, r[1])), st.s[4])
                st.pgc, prog = s.chapters[r[1] - 1][r[2] - 1]
                q = self.chain(st)
                at = q.programs[prog - 1] if q and 0 < prog <= len(q.programs) else 1
            elif kind == "first":
                st.where, st.pgc = FIRST, 0
            elif kind == "main":
                st.where, st.pgc = MAIN, self.entry(self.dvd.menus, r[1])
            elif kind == "main page":
                st.where, st.pgc = MAIN, r[1]
            elif kind == "set menu":
                st.set, st.where = r[1], SETMENU
                st.pgc = self.entry(self.table(st), r[2])
            elif kind == "pgc":
                st.pgc = r[1]
            elif kind == "ptt":
                if st.where != TITLE:
                    return STOP
                s = self.dvd.sets[st.set]                     # like a chapter jump, but nothing runs first
                if not 0 < st.s[5] <= len(s.chapters) or not 0 < r[1] <= len(s.chapters[st.s[5] - 1]):
                    return STOP
                fresh, st.s[7] = False, r[1]
                st.pgc, prog = s.chapters[st.s[5] - 1][r[1] - 1]
                q = self.chain(st)
                at = q.programs[prog - 1] if q and 0 < prog <= len(q.programs) else 1
            elif kind == "program":
                fresh = False
                at = p.programs[r[1] - 1] if p and 0 < r[1] <= len(p.programs) else 1
            elif kind == "cell":
                fresh, at = False, r[1]
            elif kind == "link":
                n, g = r[1], p.program_of(max(1, cell)) if p else 1
                if n == 16:                                   # back into the video that was left
                    if not st.back:
                        return STOP
                    st.where, (st.set, st.pgc, c) = TITLE, st.back
                    return "title", (TITLE, st.set, st.pgc), c
                if n in (1, 2, 3):
                    fresh, at = False, max(1, cell + (0, 0, 1, -1)[n])
                elif n in (5, 6, 7):
                    g += (0, 1, -1)[n - 5]
                    fresh = False
                    at = p.programs[max(1, g) - 1] if p and g <= len(p.programs) else len(p.cells) + 1
                elif n in (10, 11, 12):
                    st.pgc = (p.next, p.prev, p.up)[n - 10]
                elif n == 13:
                    fresh, at = False, len(p.cells) + 1
                elif n != 9:
                    return None
            p = self.chain(st)
            if not p:
                return STOP
            if fresh:
                r = self.program(p.pre, st)
                if r:
                    cell = 0
                    continue
            r = self.play(st, at, True)
            if r and r[0] == "more":
                r, cell = r[1], r[2]
                continue
            return r

    def play(self, st, cell, inner=False):
        """Show the cells from this one on; without buttons a page is only an animation and ends by itself."""
        p = self.chain(st)
        if st.where == TITLE and cell <= len(p.cells) and not (p.time < 120 and any(
                self.shows(st.where, st.set, st.pgc, i) for i in range(cell, len(p.cells) + 1))):
            return "title", (TITLE, st.set, st.pgc), p.program_of(cell)
        r = None
        while cell <= len(p.cells):
            if self.shows(st.where, st.set if st.where != MAIN else 0, st.pgc, cell):
                return "page", (st.where, st.set if st.where != MAIN else 0, st.pgc, cell)
            c = p.cells[cell - 1]
            if c.cmd and c.cmd <= len(p.cellcmd):
                r = self.command(p.cellcmd[c.cmd - 1], st)
                if r:
                    break
            cell += 1
        if not r:
            r = self.program(p.post, st) or (("pgc", p.next) if p.next else STOP)
        if inner:
            return "more", r, cell
        self.hops = 0
        return self.jump(r, st, cell)
