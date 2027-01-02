// SIGIL visual generator — stage 3, exact TVM port of src/sigil.mjs.
// The output is TEP-64 ContentData: 0x00 marker followed by the raw SVG bytes
// packed into snake cells of at most 127 bytes.

import "SigilCommon"

struct Palette {
    ink: string
    frame: string
    line: string
    primary: string
    secondary: string
    accent: string
}

struct Vec {
    x: int
    y: int
}

struct Pt {
    x: int
    y: int
}

struct CPt {
    x: int
    y: int
    xc: int
    yc: int
}

// 16 unit vectors at 22.5 degree steps, scaled by 4096.
const VX = [4096, 3784, 2896, 1567, 0, -1567, -2896, -3784, -4096, -3784, -2896, -1567, 0, 1567, 2896, 3784];
const VY = [0, 1567, 2896, 3784, 4096, 3784, 2896, 1567, 0, -1567, -2896, -3784, -4096, -3784, -2896, -1567];

const TICK_SEGMENTS_8 = ["M146 044V052M146 956V948M044 146H052M956 146H948", "M244 044V052M244 956V948M044 244H052M956 244H948", "M342 044V052M342 956V948M044 342H052M956 342H948", "M440 044V052M440 956V948M044 440H052M956 440H948", "M560 044V052M560 956V948M044 560H052M956 560H948", "M658 044V052M658 956V948M044 658H052M956 658H948", "M756 044V052M756 956V948M044 756H052M956 756H948", "M854 044V052M854 956V948M044 854H052M956 854H948"];
const TICK_SEGMENTS_16 = ["M146 044V060M146 956V940M044 146H060M956 146H940", "M244 044V060M244 956V940M044 244H060M956 244H940", "M342 044V060M342 956V940M044 342H060M956 342H940", "M440 044V060M440 956V940M044 440H060M956 440H940", "M560 044V060M560 956V940M044 560H060M956 560H940", "M658 044V060M658 956V940M044 658H060M956 658H940", "M756 044V060M756 956V940M044 756H060M956 756H940", "M854 044V060M854 956V940M044 854H060M956 854H940"];


fun paletteNocturne(): Palette {
    return { ink: "#080b12", frame: "#26344b", line: "#5d6f89", primary: "#e3c26b", secondary: "#66c9c0", accent: "#f6f0df" };
}

fun paletteGraphite(): Palette {
    return { ink: "#090b0e", frame: "#2b313a", line: "#6c7682", primary: "#d9d3c1", secondary: "#9db8c9", accent: "#ffffff" };
}

fun paletteBlueHour(): Palette {
    return { ink: "#060b17", frame: "#1d3158", line: "#47618f", primary: "#dfbf7d", secondary: "#6fa8ff", accent: "#f0f5ff" };
}

fun paletteBottleGreen(): Palette {
    return { ink: "#06100d", frame: "#1b352e", line: "#446e64", primary: "#d7b06b", secondary: "#77d6c0", accent: "#f3ecd9" };
}

fun paletteUltramarine(): Palette {
    return { ink: "#070b1b", frame: "#1d2d58", line: "#4a63a2", primary: "#e9d6a2", secondary: "#7fa8ff", accent: "#f7f4e8" };
}

fun paletteVerdigris(): Palette {
    return { ink: "#06110f", frame: "#1b3832", line: "#456e64", primary: "#d8af62", secondary: "#60d8bc", accent: "#f3ecda" };
}

fun paletteViolet(): Palette {
    return { ink: "#0b0817", frame: "#2a1d46", line: "#62508f", primary: "#e4d7ff", secondary: "#b489ff", accent: "#fbf7ff" };
}

fun paletteOxblood(): Palette {
    return { ink: "#120709", frame: "#3b1b23", line: "#7a4650", primary: "#f0c3b0", secondary: "#e0646e", accent: "#fff0e6" };
}

fun paletteSolar(): Palette {
    return { ink: "#0b0906", frame: "#3a2f1e", line: "#8a744a", primary: "#f0c96a", secondary: "#58d8b3", accent: "#fff6dc" };
}

fun paletteFor(h0: int, index: int): Palette {
    if ((h0 & 0x3f) == 0) {
        return paletteSolar();
    }
    if ((h0 & 0x0f) == 0) {
        return (index & 0x01) == 0 ? paletteViolet() : paletteOxblood();
    }
    if ((h0 & 0x07) == 0) {
        return (index & 0x01) == 0 ? paletteUltramarine() : paletteVerdigris();
    }
    // Common palettes cycle by edition index so adjacent common seals always
    // carry a different background family. Rarity tiers remain seed-driven.
    val common = index & 0x03;
    if (common == 0) {
        return paletteNocturne();
    }
    if (common == 1) {
        return paletteGraphite();
    }
    if (common == 2) {
        return paletteBlueHour();
    }
    return paletteBottleGreen();
}

fun bitAt(seed: int, pos: int): int {
    return (seed >> (255 - pos)) & 1;
}

fun bitsAt(seed: int, start: int, len: int): int {
    return (seed >> (256 - start - len)) & ((1 << len) - 1);
}

// Tolk division rounds toward negative infinity; the TypeScript prototype
// uses Math.trunc, hence this explicit truncation helper.
fun truncDiv(a: int, b: int): int {
    if (a >= 0) {
        return a / b;
    }
    return -((-a) / b);
}

fun vector(dir: int): Vec {
    val d = ((dir % 16) + 16) % 16;
    return { x: VX.get(d), y: VY.get(d) };
}

fun point(dir: int, radius: int): Pt {
    val v = vector(dir);
    return {
        x: 500 + truncDiv(v.x * radius, 4096),
        y: 500 + truncDiv(v.y * radius, 4096),
    };
}

fun rotate90(p: Pt): Pt {
    return { x: 1000 - p.y, y: p.x };
}

// Four station points at 90-degree steps, starting at baseDir.
fun make4(baseDir: int, radius: int): array<Pt> {
    val p0 = point(baseDir, radius);
    val p1 = rotate90(p0);
    val p2 = rotate90(p1);
    val p3 = rotate90(p2);
    return [p0, p1, p2, p3];
}

// All 16 direction points for one radius, in j = 0..15 order. Only four
// multiplications/divisions are performed; the rest are exact 90-degree
// rotations of those coordinates.
fun make16(baseDir: int, radius: int): array<Pt> {
    val p0 = point(baseDir, radius);
    val p1 = point(baseDir + 1, radius);
    val p2 = point(baseDir + 2, radius);
    val p3 = point(baseDir + 3, radius);
    return [
        p0, p1, p2, p3,
        rotate90(p0), rotate90(p1), rotate90(p2), rotate90(p3),
        rotate90(rotate90(p0)), rotate90(rotate90(p1)), rotate90(rotate90(p2)), rotate90(rotate90(p3)),
        rotate90(rotate90(rotate90(p0))), rotate90(rotate90(rotate90(p1))), rotate90(rotate90(rotate90(p2))), rotate90(rotate90(rotate90(p3))),
    ];
}

// Eight points at every 45 degrees, starting at baseDir: indices k map to
// directions baseDir + 2*k. Only two point computations are needed.
fun make8Even(baseDir: int, radius: int): array<Pt> {
    val p0 = point(baseDir, radius);
    val p1 = point(baseDir + 2, radius);
    return [
        p0, p1,
        rotate90(p0), rotate90(p1),
        rotate90(rotate90(p0)), rotate90(rotate90(p1)),
        rotate90(rotate90(rotate90(p0))), rotate90(rotate90(rotate90(p1))),
    ];
}

fun codePoint(p: Pt): CPt {
    return { x: p.x, y: p.y, xc: int3Code(p.x), yc: int3Code(p.y) };
}

fun make8CodedEven(baseDir: int, radius: int): array<CPt> {
    val pts = make8Even(baseDir, radius);
    var coded: array<CPt> = [];
    var i = 0;
    while (i < 8) {
        coded.push(codePoint(pts.get(i)));
        i += 1;
    }
    return coded;
}

struct Writer {
    chunks: array<cell> = []
    cur: builder
}

fun newWriter(): Writer {
    return {
        chunks: [],
        cur: beginCell().storeUint(0x00, 8),
    };
}

fun Writer.writeByte(mutate self, b: int) {
    self.cur.storeUint(b, 8);
    if (self.cur.bitsCount() == 1016) {
        self.chunks.push(self.cur.endCell());
        self.cur = beginCell();
    }
}

fun int3Code(n: int): int {
    val hundredsRest = divMod(n, 100);
    val tensOnes = divMod(hundredsRest.1, 10);
    return (48 + hundredsRest.0) * 65536 + (48 + tensOnes.0) * 256 + (48 + tensOnes.1);
}

// Fast path: write a packed 24/56/128-bit ASCII run in one builder call when
// it fits into the current 127-byte chunk; otherwise fall back to bytes.
fun Writer.writePacked24(mutate self, code: int) {
    if (self.cur.bitsCount() <= 992) {
        self.cur.storeUint(code, 24);
        if (self.cur.bitsCount() == 1016) {
            self.chunks.push(self.cur.endCell());
            self.cur = beginCell();
        }
    } else {
        self.writeByte((code >> 16) & 255);
        self.writeByte((code >> 8) & 255);
        self.writeByte(code & 255);
    }
}

fun Writer.writePacked56(mutate self, code: int) {
    if (self.cur.bitsCount() <= 960) {
        self.cur.storeUint(code, 56);
        if (self.cur.bitsCount() == 1016) {
            self.chunks.push(self.cur.endCell());
            self.cur = beginCell();
        }
    } else {
        var shift = 48;
        while (shift >= 0) {
            self.writeByte((code >> shift) & 255);
            shift -= 8;
        }
    }
}

fun Writer.writePacked128(mutate self, code: int) {
    if (self.cur.bitsCount() <= 888) {
        self.cur.storeUint(code, 128);
        if (self.cur.bitsCount() == 1016) {
            self.chunks.push(self.cur.endCell());
            self.cur = beginCell();
        }
    } else {
        var shift = 120;
        while (shift >= 0) {
            self.writeByte((code >> shift) & 255);
            shift -= 8;
        }
    }
}

// All markup/color literals in this file are at most 127 bytes, so the
// compiler stores each as a single cell with no references.
fun Writer.writeAscii(mutate self, text: string) {
    var s = text.beginParse();
    val bits = s.remainingBitsCount();
    assert (s.remainingRefsCount() == 0) throw 0xffff;
    val freeBits = 1016 - self.cur.bitsCount();
    if (bits <= freeBits) {
        self.cur.storeSlice(s);
    } else {
        val prefix = s.loadBits(freeBits);
        self.cur.storeSlice(prefix);
        self.chunks.push(self.cur.endCell());
        self.cur = beginCell();
        if (s.remainingBitsCount() > 0) {
            self.cur.storeSlice(s);
        }
    }
    if (self.cur.bitsCount() == 1016) {
        self.chunks.push(self.cur.endCell());
        self.cur = beginCell();
    }
}

fun Writer.finish(mutate self): cell {
    if (self.cur.bitsCount() > 0) {
        self.chunks.push(self.cur.endCell());
    }
    var i = self.chunks.size() - 1;
    var tail = self.chunks.get(i);
    while (i > 0) {
        i -= 1;
        val previous = self.chunks.get(i);
        tail = beginCell().storeSlice(previous.beginParse()).storeRef(tail).endCell();
    }
    return tail;
}

fun Writer.writeInt3(mutate self, n: int) {
    self.writePacked24(int3Code(n));
}

fun Writer.writePolyPointPt(mutate self, p: Pt) {
    self.writePolyCode(p.x, p.y);
}

fun Writer.writePolyCode(mutate self, x: int, y: int) {
    self.writePacked56(polyCodeOf(x, y));
}

fun polyCodeOf(x: int, y: int): int {
    return (((int3Code(x) << 8) | 44) << 24) | int3Code(y);
}

fun Writer.writeLineSegmentPts(mutate self, a: Pt, b: Pt) {
    val aCode = (((int3Code(a.x) << 8) | 32) << 24) | int3Code(a.y);
    val bCode = (((int3Code(b.x) << 8) | 32) << 24) | int3Code(b.y);
    var code = 77;
    code = (code << 56) | aCode;
    code = (code << 8) | 76;
    code = (code << 56) | bCode;
    self.writePacked128(code);
}

fun CPt.toPt(self): Pt {
    return { x: self.x, y: self.y };
}

fun Writer.writeLineSegmentCPt(mutate self, a: CPt, b: CPt) {
    val aCode = (((a.xc << 8) | 32) << 24) | a.yc;
    val bCode = (((b.xc << 8) | 32) << 24) | b.yc;
    var code = 77;
    code = (code << 56) | aCode;
    code = (code << 8) | 76;
    code = (code << 56) | bCode;
    self.writePacked128(code);
}

fun Writer.writeCircleAtPoint(mutate self, p: Pt, circleRadius: int) {
    self.writeAscii("<circle cx=\"");
    self.writeInt3(p.x);
    self.writeAscii("\" cy=\"");
    self.writeInt3(p.y);
    self.writeAscii("\" r=\"");
    self.writeInt3(circleRadius);
    self.writeAscii("\"/>");
}

fun Writer.writeCircleCoded(mutate self, p: CPt, circleRadius: int) {
    self.writeAscii("<circle cx=\"");
    self.writePacked24(p.xc);
    self.writeAscii("\" cy=\"");
    self.writePacked24(p.yc);
    self.writeAscii("\" r=\"");
    self.writeInt3(circleRadius);
    self.writeAscii("\"/>");
}

fun Writer.writeDiamondAtCentre(mutate self, centre: Pt, dir: int, halfSize: int, fill: string, withFill: bool) {
    val d0 = vector(dir);
    val ox0 = truncDiv(d0.x * halfSize, 4096);
    val oy0 = truncDiv(d0.y * halfSize, 4096);
    // The tangential axis is vector(dir + 4) = (-dy, dx), so its scaled
    // offsets are obtained from (ox0, oy0) without a second vector lookup.
    val ox1 = -oy0;
    val oy1 = ox0;
    self.writeAscii("<polygon points=\"");
    self.writePolyCode(centre.x + ox0, centre.y + oy0);
    self.writeByte(32);
    self.writePolyCode(centre.x + ox1, centre.y + oy1);
    self.writeByte(32);
    self.writePolyCode(centre.x - ox0, centre.y - oy0);
    self.writeByte(32);
    self.writePolyCode(centre.x - ox1, centre.y - oy1);
    if (withFill) {
        self.writeAscii("\" fill=\"");
        self.writeAscii(fill);
        self.writeAscii("\" opacity=\".8\"/>");
    } else {
        self.writeAscii("\"/>");
    }
}

fun generateImageData(seed: int, index: int): cell {
    val h0 = bitsAt(seed, 0, 8);
    val pal = paletteFor(h0, index);
    val ink = pal.ink;
    val frame = pal.frame;
    val line = pal.line;
    val primary = pal.primary;
    val secondary = pal.secondary;
    val accent = pal.accent;

    val phase = bitAt(seed, 9);
    val rOrbit = 382 - 2 * bitsAt(seed, 10, 3);
    val rOuter = 338 - 2 * bitsAt(seed, 13, 3);
    val rInner = 288 - 2 * bitsAt(seed, 16, 3);
    val rHalo = 232 - 2 * bitsAt(seed, 19, 3);
    val coreDist = 76 + 4 * bitsAt(seed, 24, 3);
    val coreRadius = 82 + 3 * bitsAt(seed, 27, 3);
    val starOuter = 118 + 4 * bitsAt(seed, 30, 3);
    val starInner = 40 + 3 * bitsAt(seed, 33, 3);
    val coreDiamond = 20 + 2 * bitsAt(seed, 36, 2);
    val rayGap = 10 + 2 * bitsAt(seed, 38, 3);
    val chordOffset = 2 + (bitsAt(seed, 41, 2) & 1);
    val shardFillMask = bitsAt(seed, 48, 8);
    val shardSize = 12 + 2 * bitsAt(seed, 56, 3);
    val tickMask = bitsAt(seed, 59, 8);
    val innerNodeRadius = 4 + bitsAt(seed, 67, 2);
    val outerNodeSize = 10 + bitsAt(seed, 69, 3);
    val rosetteInnerDist = coreDist * 72 / 100;
    val rosetteInnerRadius = coreRadius * 72 / 100;

    var w = newWriter();
    w.writeAscii("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 1000 1000\" width=\"1000\" height=\"1000\">");
    w.writeAscii("<rect width=\"1000\" height=\"1000\" fill=\"");
    w.writeAscii(ink);
    w.writeAscii("\"/><circle cx=\"500\" cy=\"500\" r=\"406\" fill=\"");
    w.writeAscii(secondary);
    w.writeAscii("\" opacity=\".028\"/><circle cx=\"500\" cy=\"500\" r=\"272\" fill=\"");
    w.writeAscii(primary);
    w.writeAscii("\" opacity=\".038\"/><g stroke-linecap=\"round\" stroke-linejoin=\"round\">");

    // Technical frame.
    w.writeAscii("<g fill=\"none\" stroke=\"");
    w.writeAscii(frame);
    w.writeAscii("\" stroke-width=\"2\"><rect x=\"044\" y=\"044\" width=\"912\" height=\"912\"/>");
    w.writeAscii("<rect x=\"060\" y=\"060\" width=\"880\" height=\"880\" stroke-width=\"1\" opacity=\".7\"/></g>");
    w.writeAscii("<g fill=\"none\" stroke=\"");
    w.writeAscii(frame);
    w.writeAscii("\" stroke-width=\"1\" opacity=\".42\"><polygon points=\"940,500 500,940 060,500 500,060\"/>");
    w.writeAscii("<path d=\"M500 060V940M060 500H940\" opacity=\".5\"/></g>");
    w.writeAscii("<path d=\"M044 112V044H112M888 044H956V112M956 888V956H888M112 956H044V888\" fill=\"none\" stroke=\"");
    w.writeAscii(primary);
    w.writeAscii("\" stroke-width=\"1.5\" opacity=\".58\"/>");

    w.writeAscii("<path d=\"");
    var ti = 0;
    while (ti < 8) {
        val len = ((tickMask >> (7 - ti)) & 1) == 1 ? 16 : 8;
        val segment = len == 16 ? TICK_SEGMENTS_16.get(ti) : TICK_SEGMENTS_8.get(ti);
        w.writeAscii(segment);
        ti += 1;
    }
    w.writeAscii("\" fill=\"none\" stroke=\"");
    w.writeAscii(line);
    w.writeAscii("\" stroke-width=\"1\" opacity=\".72\"/>");

    // Concentric orbital rails.
    w.writeAscii("<g fill=\"none\" stroke=\"");
    w.writeAscii(line);
    w.writeAscii("\" stroke-width=\"1\"><circle cx=\"500\" cy=\"500\" r=\"");
    w.writeInt3(rOrbit);
    w.writeAscii("\" stroke=\"");
    w.writeAscii(secondary);
    w.writeAscii("\" stroke-width=\"1.5\" opacity=\".6\" stroke-dasharray=\"2 11\"/><circle cx=\"500\" cy=\"500\" r=\"");
    w.writeInt3(rOuter);
    w.writeAscii("\" stroke=\"");
    w.writeAscii(line);
    w.writeAscii("\" opacity=\".82\" stroke-dasharray=\"24 7 2 7\"/><circle cx=\"500\" cy=\"500\" r=\"");
    w.writeInt3(rInner);
    w.writeAscii("\" stroke=\"");
    w.writeAscii(primary);
    w.writeAscii("\" stroke-width=\"1.2\" opacity=\".4\" stroke-dasharray=\"1 8\"/><circle cx=\"500\" cy=\"500\" r=\"");
    w.writeInt3(rHalo);
    w.writeAscii("\" stroke=\"");
    w.writeAscii(frame);
    w.writeAscii("\" opacity=\".95\"/><circle cx=\"500\" cy=\"500\" r=\"");
    w.writeInt3(rHalo + 12);
    w.writeAscii("\" stroke=\"");
    w.writeAscii(line);
    w.writeAscii("\" opacity=\".35\"/></g>");

    // Principal and wedge rays.
    var rayHalo8 = make8Even(phase, rHalo + rayGap);
    var rayIn8 = make8Even(phase, rInner - 10);
    var rayOuter8 = make8Even(phase + 1, rOuter + 10);
    var rayOrbit8 = make8Even(phase + 1, rOrbit - 8);
    w.writeAscii("<g fill=\"none\"><path d=\"");
    var k = 0;
    while (k < 8) {
        w.writeLineSegmentPts(rayHalo8.get(k), rayIn8.get(k));
        k += 1;
    }
    w.writeAscii("\" stroke=\"");
    w.writeAscii(primary);
    w.writeAscii("\" stroke-width=\"1.5\" opacity=\".44\"/><path d=\"");
    k = 0;
    while (k < 8) {
        w.writeLineSegmentPts(rayOuter8.get(k), rayOrbit8.get(k));
        k += 1;
    }
    w.writeAscii("\" stroke=\"");
    w.writeAscii(secondary);
    w.writeAscii("\" stroke-width=\"1.1\" opacity=\".55\"/></g>");

    // Reuse the 8-point station arrays across constellation and nodes.
    var inner8 = make8CodedEven(phase, rInner);
    var outer8 = make8CodedEven(phase + 1, rOuter);

    // Inner octagon, outer octagon, web and chords.
    w.writeAscii("<g fill=\"none\"><path d=\"");
    k = 0;
    while (k < 8) {
        w.writeLineSegmentCPt(inner8.get(k), inner8.get((k + 1) % 8));
        k += 1;
    }
    k = 0;
    while (k < 8) {
        w.writeLineSegmentCPt(outer8.get(k), outer8.get((k + 1) % 8));
        k += 1;
    }
    w.writeAscii("\" stroke=\"");
    w.writeAscii(line);
    w.writeAscii("\" stroke-width=\"1.2\" opacity=\".58\"/><path d=\"");
    k = 0;
    while (k < 8) {
        w.writeLineSegmentCPt(outer8.get(k), inner8.get(k));
        w.writeLineSegmentCPt(outer8.get(k), inner8.get((k + 1) % 8));
        k += 1;
    }
    w.writeAscii("\" stroke=\"");
    w.writeAscii(secondary);
    w.writeAscii("\" stroke-width=\"1\" opacity=\".48\"/><path d=\"");
    k = 0;
    while (k < 8) {
        w.writeLineSegmentCPt(outer8.get(k), inner8.get((k + chordOffset) % 8));
        k += 1;
    }
    w.writeAscii("\" stroke=\"");
    w.writeAscii(primary);
    w.writeAscii("\" stroke-width=\"1\" opacity=\".32\" stroke-dasharray=\"3 7\"/></g>");

    // Inner nodes.
    w.writeAscii("<g fill=\"");
    w.writeAscii(primary);
    w.writeAscii("\">");
    k = 0;
    while (k < 8) {
        w.writeCircleCoded(inner8.get(k), innerNodeRadius);
        k += 1;
    }
    w.writeAscii("</g>");

    // Outer nodes.
    w.writeAscii("<g fill=\"");
    w.writeAscii(accent);
    w.writeAscii("\" stroke=\"none\">");
    k = 0;
    while (k < 8) {
        w.writeDiamondAtCentre(outer8.get(k).toPt(), phase + 2 * k + 1, outerNodeSize, accent, false);
        k += 1;
    }
    w.writeAscii("</g>");

    // Seal teeth on the outer orbit.
    var orbit8 = make8Even(phase, rOrbit);
    w.writeAscii("<g stroke=\"none\">");
    k = 0;
    while (k < 8) {
        val selected = ((shardFillMask >> (7 - k)) & 1) == 1;
        w.writeDiamondAtCentre(orbit8.get(k), phase + 2 * k, shardSize, selected ? accent : secondary, true);
        k += 1;
    }
    w.writeAscii("</g>");

    // Core rosette: two rings of overlapping circles.
    var core8 = make8Even(phase, coreDist);
    var rosette8 = make8Even(phase + 1, rosetteInnerDist);
    w.writeAscii("<g fill=\"none\" stroke=\"");
    w.writeAscii(primary);
    w.writeAscii("\" stroke-width=\"1\" opacity=\".3\">");
    k = 0;
    while (k < 8) {
        w.writeCircleAtPoint(core8.get(k), coreRadius);
        k += 1;
    }
    w.writeAscii("</g><g fill=\"none\" stroke=\"");
    w.writeAscii(secondary);
    w.writeAscii("\" stroke-width=\"1\" opacity=\".24\">");
    k = 0;
    while (k < 8) {
        w.writeCircleAtPoint(rosette8.get(k), rosetteInnerRadius);
        k += 1;
    }
    w.writeAscii("</g>");

    // Two interlaced 8-point stars.
    var starOuter16 = make16(phase, starOuter);
    var starInner16 = make16(phase, starInner);
    w.writeAscii("<polygon points=\"");
    k = 0;
    while (k < 8) {
        if (k > 0) {
            w.writeByte(32);
        }
        w.writePolyPointPt(starOuter16.get(2 * k));
        w.writeByte(32);
        w.writePolyPointPt(starInner16.get(2 * k + 1));
        k += 1;
    }
    w.writeAscii("\" fill=\"");
    w.writeAscii(primary);
    w.writeAscii("\" fill-opacity=\".08\" stroke=\"");
    w.writeAscii(primary);
    w.writeAscii("\" stroke-width=\"1.5\"/>");

    w.writeAscii("<polygon points=\"");
    k = 0;
    while (k < 8) {
        if (k > 0) {
            w.writeByte(32);
        }
        w.writePolyPointPt(starOuter16.get(2 * k + 1));
        w.writeByte(32);
        w.writePolyPointPt(starInner16.get((2 * k + 2) % 16));
        k += 1;
    }
    w.writeAscii("\" fill=\"none\" stroke=\"");
    w.writeAscii(secondary);
    w.writeAscii("\" stroke-width=\"1\" opacity=\".62\"/>");

    // Central diamond and seed dot.
    var centralOuter4 = make4(phase, coreDiamond);
    w.writeAscii("<polygon points=\"");
    w.writePolyPointPt(centralOuter4.get(0));
    w.writeByte(32);
    w.writePolyPointPt(centralOuter4.get(1));
    w.writeByte(32);
    w.writePolyPointPt(centralOuter4.get(2));
    w.writeByte(32);
    w.writePolyPointPt(centralOuter4.get(3));
    w.writeAscii("\" fill=\"");
    w.writeAscii(primary);
    w.writeAscii("\" fill-opacity=\".18\" stroke=\"");
    w.writeAscii(primary);
    w.writeAscii("\" stroke-width=\"1.5\"/>");

    val innerDiamond = coreDiamond * 52 / 100;
    var centralInner4 = make4(phase + 2, innerDiamond);
    w.writeAscii("<polygon points=\"");
    w.writePolyPointPt(centralInner4.get(0));
    w.writeByte(32);
    w.writePolyPointPt(centralInner4.get(1));
    w.writeByte(32);
    w.writePolyPointPt(centralInner4.get(2));
    w.writeByte(32);
    w.writePolyPointPt(centralInner4.get(3));
    w.writeAscii("\" fill=\"");
    w.writeAscii(accent);
    w.writeAscii("\" fill-opacity=\".75\" stroke=\"none\"/>");

    val dotRadius = max(4, coreDiamond * 22 / 100);
    w.writeAscii("<circle cx=\"500\" cy=\"500\" r=\"");
    w.writeInt3(dotRadius);
    w.writeAscii("\" fill=\"");
    w.writeAscii(primary);
    w.writeAscii("\" stroke=\"none\"/>");

    w.writeAscii("</g></svg>");
    return w.finish();
}

// Optional TEP-64 `attributes` helpers used by the Stage 6 Testnet rehearsal.
// The tree-shaken lean Mainnet build does not reference them, so they add no
// bytecode or mint gas. The four traits are deterministic functions of seed.
// Pre-rendered JSON prefixes keep the hot mint path to two string copies.
// Every prefix is <= 126 bytes, so it fits one TEP-64 snake cell.
fun attributePrefix(h0: int, index: int): string {
    if ((h0 & 0x3f) == 0) {
        return "[{\"trait_type\":\"Tier\",\"value\":\"Ultra\"},{\"trait_type\":\"Palette\",\"value\":\"Solar Relic\"";
    }
    if ((h0 & 0x0f) == 0) {
        return (index & 0x01) == 0
            ? "[{\"trait_type\":\"Tier\",\"value\":\"Rare\"},{\"trait_type\":\"Palette\",\"value\":\"Violet Palladium\""
            : "[{\"trait_type\":\"Tier\",\"value\":\"Rare\"},{\"trait_type\":\"Palette\",\"value\":\"Oxblood Rose\"";
    }
    if ((h0 & 0x07) == 0) {
        return (index & 0x01) == 0
            ? "[{\"trait_type\":\"Tier\",\"value\":\"Uncommon\"},{\"trait_type\":\"Palette\",\"value\":\"Ultramarine Electrum\""
            : "[{\"trait_type\":\"Tier\",\"value\":\"Uncommon\"},{\"trait_type\":\"Palette\",\"value\":\"Verdigris Aurum\"";
    }
    val common = index & 0x03;
    if (common == 0) {
        return "[{\"trait_type\":\"Tier\",\"value\":\"Common\"},{\"trait_type\":\"Palette\",\"value\":\"Nocturne Or\"";
    }
    if (common == 1) {
        return "[{\"trait_type\":\"Tier\",\"value\":\"Common\"},{\"trait_type\":\"Palette\",\"value\":\"Graphite Argent\"";
    }
    if (common == 2) {
        return "[{\"trait_type\":\"Tier\",\"value\":\"Common\"},{\"trait_type\":\"Palette\",\"value\":\"Blue Hour\"";
    }
    return "[{\"trait_type\":\"Tier\",\"value\":\"Common\"},{\"trait_type\":\"Palette\",\"value\":\"Bottle Green\"";
}

// Suffix index = core * 4 + orbit.
const ATTRIBUTE_SUFFIXES = [
    "},{\"trait_type\":\"Core\",\"value\":\"Crown\"},{\"trait_type\":\"Orbit\",\"value\":\"Equinox\"}]",
    "},{\"trait_type\":\"Core\",\"value\":\"Crown\"},{\"trait_type\":\"Orbit\",\"value\":\"Solstice\"}]",
    "},{\"trait_type\":\"Core\",\"value\":\"Crown\"},{\"trait_type\":\"Orbit\",\"value\":\"Apogee\"}]",
    "},{\"trait_type\":\"Core\",\"value\":\"Crown\"},{\"trait_type\":\"Orbit\",\"value\":\"Perigee\"}]",
    "},{\"trait_type\":\"Core\",\"value\":\"Halo\"},{\"trait_type\":\"Orbit\",\"value\":\"Equinox\"}]",
    "},{\"trait_type\":\"Core\",\"value\":\"Halo\"},{\"trait_type\":\"Orbit\",\"value\":\"Solstice\"}]",
    "},{\"trait_type\":\"Core\",\"value\":\"Halo\"},{\"trait_type\":\"Orbit\",\"value\":\"Apogee\"}]",
    "},{\"trait_type\":\"Core\",\"value\":\"Halo\"},{\"trait_type\":\"Orbit\",\"value\":\"Perigee\"}]",
    "},{\"trait_type\":\"Core\",\"value\":\"Prism\"},{\"trait_type\":\"Orbit\",\"value\":\"Equinox\"}]",
    "},{\"trait_type\":\"Core\",\"value\":\"Prism\"},{\"trait_type\":\"Orbit\",\"value\":\"Solstice\"}]",
    "},{\"trait_type\":\"Core\",\"value\":\"Prism\"},{\"trait_type\":\"Orbit\",\"value\":\"Apogee\"}]",
    "},{\"trait_type\":\"Core\",\"value\":\"Prism\"},{\"trait_type\":\"Orbit\",\"value\":\"Perigee\"}]",
    "},{\"trait_type\":\"Core\",\"value\":\"Abyss\"},{\"trait_type\":\"Orbit\",\"value\":\"Equinox\"}]",
    "},{\"trait_type\":\"Core\",\"value\":\"Abyss\"},{\"trait_type\":\"Orbit\",\"value\":\"Solstice\"}]",
    "},{\"trait_type\":\"Core\",\"value\":\"Abyss\"},{\"trait_type\":\"Orbit\",\"value\":\"Apogee\"}]",
    "},{\"trait_type\":\"Core\",\"value\":\"Abyss\"},{\"trait_type\":\"Orbit\",\"value\":\"Perigee\"}]",
];

fun attributeSuffix(seed: int): string {
    val core = (bitsAt(seed, 24, 3) ^ bitsAt(seed, 36, 2)) & 0x03;
    val orbit = (bitsAt(seed, 10, 3) ^ bitsAt(seed, 41, 2)) & 0x03;
    return ATTRIBUTE_SUFFIXES.get(core * 4 + orbit);
}

// Return TEP-64 content data: 0x00 followed by the compact JSON, packed in
// 127-byte snake cells exactly like image_data and the TypeScript reference.
fun generateAttributesData(seed: int, index: int): cell {
    val h0 = bitsAt(seed, 0, 8);
    var w = newWriter();
    w.writeAscii(attributePrefix(h0, index));
    w.writeAscii(attributeSuffix(seed));
    return w.finish();
}
