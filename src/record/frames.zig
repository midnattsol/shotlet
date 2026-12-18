//! The latest picture of the recorded area, handed from PipeWire's thread
//! to the encoder's: three buffers, so the producer always has one to
//! fill while the encoder reads another and a third holds the newest.
//! Memory stays at three frames however far the encoder lags (it then
//! repeats or skips pictures, never queues them).

const std = @import("std");
const sync = @import("../sync.zig");
const geom = @import("../geom.zig");
const media = @import("../platform/api.zig").record;

pub const Latest = struct {
    gpa: std.mem.Allocator,
    mutex: sync.Mutex = .{},
    arrived: sync.Event = .{},
    bufs: [3][]u32 = .{ &.{}, &.{}, &.{} },
    width: u32 = 0,
    height: u32 = 0,
    /// newest complete buffer, the one the encoder reads (null: none)
    front: ?u2 = null,
    reading: ?u2 = null,
    /// pictures received; when the first arrived (monotonic ns)
    count: u64 = 0,
    first_ns: i64 = 0,
    /// the logical area (in the stream's logical rect) to keep, or null
    /// for the whole frame
    crop: ?geom.Rect = null,
    stream_rect: geom.Rect = .{ .x = 0, .y = 0, .w = 1, .h = 1 },
    frozen: std.atomic.Value(bool) = .init(false),

    pub fn setFrozen(self: *Latest, value: bool) void {
        self.frozen.store(value, .release);
        self.arrived.signal();
    }

    pub fn isFrozen(self: *const Latest) bool {
        return self.frozen.load(.acquire);
    }

    pub fn deinit(self: *Latest) void {
        for (self.bufs) |b| self.gpa.free(b);
    }

    /// The pixel area of a w x h frame to keep (the size is fixed by the
    /// first frame: later ones of another size are cropped or padded).
    fn area(self: *const Latest, w: u32, h: u32) ?geom.Rect {
        const c = self.crop orelse return .ofSize(w, h);
        var r = self.stream_rect;
        if (r.w <= 0 or r.h <= 0) r = .{ .x = r.x, .y = r.y, .w = @intCast(w), .h = @intCast(h) };
        return geom.toFramePixels(c, r, w, h);
    }

    /// PipeWire callback: copy the area out of the mapped buffer.
    pub fn onVideo(ctx: *anyopaque, raw: *const media.Raw) void {
        const self: *Latest = @ptrCast(@alignCast(ctx));
        if (self.isFrozen()) return;
        const a = self.area(raw.width, raw.height) orelse return;
        if (self.width == 0) self.allocate(@intCast(a.w), @intCast(a.h)) catch return;
        self.mutex.lock();
        const slot: u2 = for (0..3) |i| {
            const s: u2 = @intCast(i);
            if (self.front != s and self.reading != s) break s;
        } else unreachable;
        self.mutex.unlock();
        copyArea(self.bufs[slot], self.width, self.height, raw, a);
        self.mutex.lock();
        if (self.isFrozen()) {
            self.mutex.unlock();
            return;
        }
        self.front = slot;
        if (self.count == 0) self.first_ns = raw.time_ns;
        self.count += 1;
        self.mutex.unlock();
        self.arrived.signal();
    }

    fn allocate(self: *Latest, w: u32, h: u32) !void {
        errdefer for (&self.bufs) |*b| {
            self.gpa.free(b.*);
            b.* = &.{};
        };
        for (&self.bufs) |*b| b.* = try self.gpa.alloc(u32, @as(usize, w) * h);
        self.height = h;
        @atomicStore(u32, &self.width, w, .release);
    }

    /// Pin the newest picture and read its sequence under the same lock.
    /// No new picture leaves the previous one pinned.
    pub fn acquireNew(self: *Latest, seen: *u64) ?[]const u32 {
        self.mutex.lock();
        defer self.mutex.unlock();
        if (self.count == seen.*) return null;
        const f = self.front orelse return null;
        seen.* = self.count;
        self.reading = f;
        return self.bufs[f];
    }

    pub fn received(self: *Latest) u64 {
        self.mutex.lock();
        defer self.mutex.unlock();
        return self.count;
    }
};

/// Copy area `a` of `raw` into dst (w x h), as 0xFFRRGGBB.
fn copyArea(dst: []u32, w: u32, h: u32, raw: *const media.Raw, a: geom.Rect) void {
    const cw = @min(w, @as(u32, @intCast(a.w)));
    const ch = @min(h, @as(u32, @intCast(a.h)));
    // A normal frame overwrites every pixel. Only a smaller source
    // needs padding, including when a previously used buffer is reused.
    if (ch < h) @memset(dst[@as(usize, ch) * w ..], 0xFF000000);
    const swap = switch (raw.format) {
        .RGBA, .RGBx => true,
        else => false,
    };
    for (0..ch) |y| {
        const src_row: [*]const u8 = raw.base + (@as(usize, @intCast(a.y)) + y) * raw.stride + @as(usize, @intCast(a.x)) * 4;
        if (cw < w) @memset(dst[y * w + cw ..][0 .. w - cw], 0xFF000000);
        const out = dst[y * w ..][0..cw];
        const src: [*]align(1) const u32 = @ptrCast(src_row);
        if (swap) {
            for (out, 0..) |*o, i| {
                const v = src[i];
                o.* = 0xFF000000 | ((v & 0xFF) << 16) | (v & 0xFF00) | ((v >> 16) & 0xFF);
            }
        } else {
            for (out, 0..) |*o, i| o.* = src[i] | 0xFF000000;
        }
    }
}

test "the area is cropped out and converted" {
    const gpa = std.testing.allocator;
    var l: Latest = .{ .gpa = gpa, .crop = .{ .x = 2, .y = 1, .w = 2, .h = 2 }, .stream_rect = .{ .x = 0, .y = 0, .w = 4, .h = 4 } };
    defer l.deinit();
    var px: [16]u32 = undefined;
    for (&px, 0..) |*p, i| p.* = @intCast(i);
    const raw: media.Raw = .{ .base = @ptrCast(&px), .stride = 16, .width = 4, .height = 4, .format = .BGRx, .time_ns = 5 };
    var seen: u64 = 0;
    try std.testing.expect(l.acquireNew(&seen) == null);
    Latest.onVideo(&l, &raw);
    const f = l.acquireNew(&seen).?;
    try std.testing.expect(l.acquireNew(&seen) == null);
    try std.testing.expectEqualSlices(u32, &.{ 0xFF000006, 0xFF000007, 0xFF00000A, 0xFF00000B }, f);
    // the producer never writes the buffer being read
    Latest.onVideo(&l, &raw);
    Latest.onVideo(&l, &raw);
    try std.testing.expect(l.front.? != l.reading.?);
    try std.testing.expectEqual(@as(u64, 3), l.received());
    try std.testing.expectEqual(@as(i64, 5), l.first_ns);
}

test "smaller source clears stale pixels in reused video buffers" {
    const src = [_]u32{0xFF123456};
    var dst: [4]u32 = @splat(0xFFFFFFFF);
    const raw: media.Raw = .{ .base = @ptrCast(&src), .stride = 4, .width = 1, .height = 1, .format = .BGRx, .time_ns = 1 };
    copyArea(&dst, 2, 2, &raw, .ofSize(1, 1));
    try std.testing.expectEqualSlices(u32, &.{ 0xFF123456, 0xFF000000, 0xFF000000, 0xFF000000 }, &dst);
}

test "paused frames skip allocation and publication until resume" {
    var l: Latest = .{ .gpa = std.testing.allocator };
    defer l.deinit();
    var pixel: u32 = 1;
    const raw: media.Raw = .{ .base = @ptrCast(&pixel), .stride = 4, .width = 1, .height = 1, .format = .BGRx, .time_ns = 1 };
    l.setFrozen(true);
    Latest.onVideo(&l, &raw);
    try std.testing.expectEqual(0, l.width);
    l.setFrozen(false);
    Latest.onVideo(&l, &raw);
    l.setFrozen(true);
    pixel = 2;
    Latest.onVideo(&l, &raw);
    try std.testing.expectEqual(1, l.received());
    l.setFrozen(false);
    Latest.onVideo(&l, &raw);
    var seen: u64 = 1;
    try std.testing.expectEqual(0xff000002, l.acquireNew(&seen).?[0]);
}
