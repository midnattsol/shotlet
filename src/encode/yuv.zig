//! Pixel conversions for the video encoders: 0xAARRGGBB to planar or semi-planar
//! YUV 4:2:0 (BT.709, limited range, as players assume for HD video);
//! `downscale` is gfx/resample.zig's box filter (GIFs with a maximum width).

const std = @import("std");

pub const Planes = struct {
    y: [*]u8,
    u: [*]u8,
    v: [*]u8,
    y_stride: usize,
    u_stride: usize,
    v_stride: usize,
    /// Interleave U and V into u for NV12 (VA-API).
    nv12: bool = false,
};

/// BT.709 limited range, 8-bit fixed point (x256).
inline fn lumaOf(r: i32, g: i32, b: i32) u8 {
    return @intCast((47 * r + 157 * g + 16 * b + 128 >> 8) + 16);
}

/// Convert w x h pixels (`stride` per row; w and h even) into `p`.
pub fn toYuv420(px: []const u32, stride: usize, w: usize, h: usize, p: Planes) void {
    band(px, stride, w, 0, h, p);
}

/// Reuse the same workers throughout a recording. A job begins and ends
/// on an even row so each chroma sample belongs to exactly one thread.
pub const Converter = struct {
    const Worker = @import("../sync.zig").Worker;
    workers: [3]Worker = @splat(.{}),
    count: ?usize = null,

    const Job = struct {
        px: []const u32,
        stride: usize,
        w: usize,
        start: usize,
        end: usize,
        planes: Planes,
        fn run(self: *Job) void {
            band(self.px, self.stride, self.w, self.start, self.end, self.planes);
        }
    };

    pub fn deinit(self: *Converter) void {
        for (&self.workers) |*worker| worker.deinit();
    }

    pub fn frame(self: *Converter, px: []const u32, stride: usize, w: usize, h: usize, p: Planes) void {
        if (w * h < 1_800_000) return toYuv420(px, stride, w, h, p);
        if (self.count == null) self.count = @min(4, std.Thread.getCpuCount() catch 1);
        const n = @min(h / 2, self.count.?);
        if (n < 2) return toYuv420(px, stride, w, h, p);
        var jobs: [3]Job = undefined;
        var start: usize = 0;
        for (0..n - 1) |i| {
            const end = (h / 2 * (i + 1) / n) * 2;
            jobs[i] = .{ .px = px, .stride = stride, .w = w, .start = start, .end = end, .planes = p };
            self.workers[i].submit(Job.run, &jobs[i]);
            start = end;
        }
        band(px, stride, w, start, h, p);
        for (self.workers[0 .. n - 1]) |*worker| worker.join();
    }
};

fn band(px: []const u32, stride: usize, w: usize, start: usize, end: usize, p: Planes) void {
    if (p.nv12) convert(true, px, stride, w, start, end, p) else convert(false, px, stride, w, start, end, p);
}

const Row = @Vector(8, u32);
const Half = @Vector(4, u32);

/// Each lane sums one 2x2 square. Values fit in ten bits.
inline fn squares(a: Row, b: Row) Half {
    const sum = a +% b;
    return @shuffle(u32, sum, undefined, @Vector(4, i32){ 0, 2, 4, 6 }) +%
        @shuffle(u32, sum, undefined, @Vector(4, i32){ 1, 3, 5, 7 });
}

inline fn channels(src: *const [8]u32, dst: *[8]u8) [3]Row {
    const c: Row = src.*;
    const mask: Row = @splat(255);
    const r = (c >> @splat(16)) & mask;
    const g = (c >> @splat(8)) & mask;
    const b = c & mask;
    const l = r *% @as(Row, @splat(47)) +% g *% @as(Row, @splat(157)) +% b *% @as(Row, @splat(16)) +% @as(Row, @splat(16 * 256 + 128));
    dst.* = @as(@Vector(8, u8), @truncate(l >> @splat(8)));
    return .{ r, g, b };
}

fn convert(comptime nv12: bool, px: []const u32, stride: usize, w: usize, start: usize, h: usize, p: Planes) void {
    std.debug.assert(w % 2 == 0 and h % 2 == 0);
    var y: usize = start;
    while (y < h) : (y += 2) {
        const r0 = px[y * stride ..][0..w];
        const r1 = px[(y + 1) * stride ..][0..w];
        const y0 = p.y[y * p.y_stride ..][0..w];
        const y1 = p.y[(y + 1) * p.y_stride ..][0..w];
        const uo = p.u[(y / 2) * p.u_stride ..][0..if (nv12) w else w / 2];
        const vo = if (nv12) undefined else p.v[(y / 2) * p.v_stride ..][0 .. w / 2];
        var x: usize = 0;
        while (w - x >= 8) : (x += 8) {
            const a = channels(r0[x..][0..8], y0[x..][0..8]);
            const b = channels(r1[x..][0..8], y1[x..][0..8]);
            const rs = squares(a[0], b[0]);
            const gs = squares(a[1], b[1]);
            const bs = squares(a[2], b[2]);
            // Bias first so all intermediate values are non-negative.
            // BT.709 chroma is in 16..240, safe to narrow unsigned.
            const bias: Half = @splat(128 * 1024 + 512);
            const u: @Vector(4, u8) = @truncate((bias -% rs *% @as(Half, @splat(26)) -% gs *% @as(Half, @splat(86)) +% bs *% @as(Half, @splat(112))) >> @splat(10));
            const v: @Vector(4, u8) = @truncate((bias +% rs *% @as(Half, @splat(112)) -% gs *% @as(Half, @splat(102)) -% bs *% @as(Half, @splat(10))) >> @splat(10));
            if (nv12) {
                uo[x..][0..8].* = @shuffle(u8, u, v, @Vector(8, i32){ 0, -1, 1, -2, 2, -3, 3, -4 });
            } else {
                uo[x / 2 ..][0..4].* = u;
                vo[x / 2 ..][0..4].* = v;
            }
        }
        while (x < w) : (x += 2) {
            var rs: i32 = 0;
            var gs: i32 = 0;
            var bs: i32 = 0;
            inline for (.{ .{ r0, y0 }, .{ r1, y1 } }) |pair| {
                inline for (0..2) |k| {
                    const c = pair[0][x + k];
                    const r: i32 = @intCast((c >> 16) & 0xFF);
                    const g: i32 = @intCast((c >> 8) & 0xFF);
                    const b: i32 = @intCast(c & 0xFF);
                    pair[1][x + k] = lumaOf(r, g, b);
                    rs += r;
                    gs += g;
                    bs += b;
                }
            }
            // averages of the 2x2 block, x4 folded into the shifts
            const u: u8 = @intCast(((-26 * rs - 86 * gs + 112 * bs + 512) >> 10) + 128);
            const v: u8 = @intCast(((112 * rs - 102 * gs - 10 * bs + 512) >> 10) + 128);
            if (nv12) {
                uo[x] = u;
                uo[x + 1] = v;
            } else {
                uo[x / 2] = u;
                vo[x / 2] = v;
            }
        }
    }
}

/// Back to RGB (tests, previews of decoded frames).
pub fn pixelOf(yv: u8, u: u8, v: u8) u32 {
    const c = @as(i32, yv) - 16;
    const d = @as(i32, u) - 128;
    const e = @as(i32, v) - 128;
    const r = std.math.clamp((298 * c + 459 * e + 128) >> 8, 0, 255);
    const g = std.math.clamp((298 * c - 55 * d - 136 * e + 128) >> 8, 0, 255);
    const b = std.math.clamp((298 * c + 541 * d + 128) >> 8, 0, 255);
    return 0xFF000000 | @as(u32, @intCast(r)) << 16 | @as(u32, @intCast(g)) << 8 | @as(u32, @intCast(b));
}

/// Area-average downscale (gfx/resample.zig's box).
pub const downscale = @import("../gfx/resample.zig").box;

test "I420 round-trips colours closely" {
    const colors = [_]u32{ 0xFF000000, 0xFFFFFFFF, 0xFFFF0000, 0xFF00FF00, 0xFF0000FF, 0xFF2A5DB0, 0xFF808080 };
    for (colors) |c| {
        const px: [4]u32 = @splat(c);
        var yb: [4]u8 = undefined;
        var ub: [1]u8 = undefined;
        var vb: [1]u8 = undefined;
        toYuv420(&px, 2, 2, 2, .{ .y = &yb, .u = &ub, .v = &vb, .y_stride = 2, .u_stride = 1, .v_stride = 1 });
        const back = pixelOf(yb[0], ub[0], vb[0]);
        for (0..3) |k| {
            const sh: u5 = @intCast(k * 8);
            const a: i32 = @intCast((c >> sh) & 0xFF);
            const b: i32 = @intCast((back >> sh) & 0xFF);
            try std.testing.expect(@abs(a - b) <= 4);
        }
    }
}

test "vector and tail pixels match scalar 2x2 conversion, with padded strides" {
    const w: usize = 22;
    const stride = 25;
    var px: [stride * 4]u32 = undefined;
    for (&px, 0..) |*p, i| p.* = @as(u32, @intCast(i)) *% 0x9E3779B9;
    for ([_]bool{ false, true }) |nv12| {
        var y: [stride * 4]u8 = @splat(0);
        var u: [stride * 2]u8 = @splat(0);
        var v: [stride * 2]u8 = @splat(0);
        toYuv420(&px, stride, w, 4, .{ .y = &y, .u = &u, .v = &v, .y_stride = stride, .u_stride = stride, .v_stride = stride, .nv12 = nv12 });
        for (0..2) |j| {
            for (0..w / 2) |i| {
                const off = 2 * (j * stride + i);
                var l: [4]u8 = undefined;
                var a: [1]u8 = undefined;
                var b: [1]u8 = undefined;
                toYuv420(px[off..], stride, 2, 2, .{ .y = &l, .u = &a, .v = &b, .y_stride = 2, .u_stride = 1, .v_stride = 1 });
                try std.testing.expectEqualSlices(u8, l[0..2], y[off..][0..2]);
                try std.testing.expectEqualSlices(u8, l[2..], y[off + stride ..][0..2]);
                try std.testing.expectEqual(a[0], u[j * stride + if (nv12) 2 * i else i]);
                try std.testing.expectEqual(b[0], if (nv12) u[j * stride + 2 * i + 1] else v[j * stride + i]);
            }
            try std.testing.expectEqual(0, y[j * stride + w]);
            try std.testing.expectEqual(0, u[j * stride + if (nv12) w else w / 2]);
        }
    }
}

test "reused workers produce the same planar and interleaved rows as one thread" {
    const alloc = std.testing.allocator;
    const w = 1918;
    const h = 950;
    const n = w * h;
    const src = try alloc.alloc(u32, n);
    defer alloc.free(src);
    const ref = try alloc.alloc(u8, n * 3 / 2);
    defer alloc.free(ref);
    const out = try alloc.alloc(u8, ref.len);
    defer alloc.free(out);
    var converter: Converter = .{};
    defer converter.deinit();
    for ([_]bool{ false, true }) |nv12| {
        for (src, 0..) |*c, i| c.* = @as(u32, @intCast(i)) *% 0x19234567;
        for ([_][]u8{ ref, out }, 0..) |dest, index| {
            const planes: Planes = .{ .y = dest.ptr, .u = dest.ptr + n, .v = dest.ptr + n + n / 4, .y_stride = w, .u_stride = if (nv12) @as(usize, w) else w / 2, .v_stride = w / 2, .nv12 = nv12 };
            if (index == 0) toYuv420(src, w, w, h, planes) else converter.frame(src, w, w, h, planes);
        }
        try std.testing.expectEqualSlices(u8, ref, out);
    }
}
