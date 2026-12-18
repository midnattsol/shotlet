//! Spotlight: a rectangle or ellipse that stays as it is while
//! everything around it is dimmed. Exported like any annotation.
//!
//! Shape fields it uses: the frame (p0, p1), `filled` (an ellipse rather
//! than a rectangle) and `number`, how much the rest is dimmed in percent.

const std = @import("std");
const shapes = @import("../shapes.zig");
const render = @import("../../gfx/render.zig");

const RectList = @import("../rect_list.zig").RectList;
const Shape = shapes.Shape;
const Rect = shapes.Rect;
const Point = shapes.Point;
const Canvas = render.Canvas;

/// Dimming levels offered in the popover, percent.
pub const levels = [3]u8{ 35, 55, 75 };
pub const default_dim: u8 = levels[1];

/// Everything: the dimming reaches the whole image.
pub fn bounds() Rect {
    const big: i32 = 1 << 24;
    return .{ .x = -big, .y = -big, .w = 2 * big, .h = 2 * big };
}

/// On the spotlight's edge, within `tol` (its inside is the picture,
/// left to the shapes under it).
pub fn hitTest(s: *const Shape, p: Point, tol: f64) bool {
    const f = s.frame();
    const t: i32 = @as(i32, @intFromFloat(@ceil(tol))) + 3;
    if (!f.expand(t).contains(p.x, p.y)) return false;
    const inner = f.expand(-t);
    return inner.isEmpty() or !inner.contains(p.x, p.y);
}

fn dimAlpha(s: *const Shape) u32 {
    const pct: u32 = if (s.number == 0) default_dim else @min(95, s.number);
    return (pct * 255 + 50) / 100;
}

/// How much of canvas pixel (x, y) is inside the spotlight, 0..1.
fn coverage(r: Rect, x: i32, y: i32) f64 {
    const rx = @max(0.5, @as(f64, @floatFromInt(r.w)) / 2.0);
    const ry = @max(0.5, @as(f64, @floatFromInt(r.h)) / 2.0);
    const dx = @as(f64, @floatFromInt(x)) + 0.5 - (@as(f64, @floatFromInt(r.x)) + rx);
    const dy = @as(f64, @floatFromInt(y)) + 0.5 - (@as(f64, @floatFromInt(r.y)) + ry);
    const f = (dx * dx) / (rx * rx) + (dy * dy) / (ry * ry) - 1.0;
    const g = @max(1e-9, @sqrt(4.0 * dx * dx / (rx * rx * rx * rx) + 4.0 * dy * dy / (ry * ry * ry * ry)));
    return std.math.clamp(0.5 - f / g, 0.0, 1.0);
}

/// A live spotlight is part of the background. Each back buffer remembers
/// its own last hole, so resizing a rectangle repaints only the strips
/// that changed. Entering, leaving or changing the dim affects all pixels.
pub const Preview = struct {
    r: Rect,
    alpha: u32,
    ellipse: bool,

    pub fn init(s: *const Shape, xf: shapes.Xform) Preview {
        return .{ .r = xf.rect(s.frame()), .alpha = dimAlpha(s), .ellipse = s.filled };
    }

    pub fn damage(old: ?Preview, new: ?Preview, screen: Rect, list: *RectList) void {
        if (std.meta.eql(old, new)) return;
        const a = old orelse return list.add(screen);
        const b = new orelse return list.add(screen);
        if (a.alpha != b.alpha) return list.add(screen);
        if (a.ellipse or b.ellipse) {
            if (Rect.intersect(Rect.unite(a.r.expand(1), b.r.expand(1)), screen)) |r| list.add(r);
            return;
        }
        var parts: [4]Rect = undefined;
        for (a.r.subtract(b.r, &parts)) |r| if (r.intersect(screen)) |c| list.add(c);
        for (b.r.subtract(a.r, &parts)) |r| if (r.intersect(screen)) |c| list.add(c);
    }

    /// Apply once to a freshly restored, clipped region of the buffer.
    pub fn paint(self: Preview, px: []u32, stride: usize, region: Rect) void {
        const r = self.r;
        var y = region.y;
        while (y < region.bottom()) : (y += 1) {
            const row = px[@as(usize, @intCast(y)) * stride ..][0..stride];
            const lo: usize = @intCast(region.x);
            const hi: usize = @intCast(region.right());
            const pad: i32 = @intFromBool(self.ellipse);
            if (y < r.y - pad or y >= r.bottom() + pad) {
                shade(row[lo..hi], self.alpha);
                continue;
            }
            const left: usize = @intCast(std.math.clamp(r.x - pad, region.x, region.right()));
            const right: usize = @intCast(std.math.clamp(r.right() + pad, region.x, region.right()));
            shade(row[lo..left], self.alpha);
            shade(row[right..hi], self.alpha);
            if (self.ellipse) self.ellipseRow(row, y, left, right);
        }
    }

    fn ellipseRow(self: Preview, row: []u32, y: i32, left: usize, right: usize) void {
        if (left == right) return;
        const r = self.r;
        const rx = @max(0.5, @as(f64, @floatFromInt(r.w)) / 2);
        const ry = @max(0.5, @as(f64, @floatFromInt(r.h)) / 2);
        const cx = @as(f64, @floatFromInt(r.x)) + rx;
        const dy = @as(f64, @floatFromInt(y - r.y)) + 0.5 - ry;
        // Bound half the gradient across the padded row. Only the two
        // narrow intervals where coverage may be fractional need sqrt.
        const margin = (rx + 1) / (rx * rx) + @abs(dy) / (ry * ry) + 1e-9;
        const t = 1 - dy * dy / (ry * ry);
        const outer = rx * @sqrt(@max(0, t + margin));
        const inner = rx * @sqrt(@max(0, t - margin));
        const a = cut(@floor(cx - outer), left, right);
        const b = cut(@ceil(cx - inner), a, right);
        const c = cut(@floor(cx + inner), b, right);
        const d = cut(@ceil(cx + outer), c, right);
        shade(row[left..a], self.alpha);
        self.edge(row, y, a, b);
        self.edge(row, y, c, d);
        shade(row[d..right], self.alpha);
    }

    fn cut(x: f64, lo: usize, hi: usize) usize {
        return std.math.clamp(@as(usize, @intFromFloat(@max(0, x))), lo, hi);
    }

    fn edge(self: Preview, row: []u32, y: i32, lo: usize, hi: usize) void {
        for (row[lo..hi], lo..) |*p, x| {
            const cov = coverage(self.r, @intCast(x), y);
            const k: u32 = @intFromFloat(@round(@as(f64, @floatFromInt(self.alpha)) * (1 - cov)));
            p.* = darken(p.*, k);
        }
    }
};

fn shade(pixels: []u32, k: u32) void {
    for (pixels) |*p| p.* = darken(p.*, k);
}

pub fn draw(canvas: *Canvas, s: *const Shape, xf: shapes.Xform) void {
    Preview.init(s, xf).paint(canvas.px, @intCast(canvas.w), .{ .x = 0, .y = 0, .w = canvas.w, .h = canvas.h });
}

fn darken(p: u32, k: u32) u32 {
    const keep = 256 - k;
    const rb = ((p & 0x00FF00FF) * keep >> 8) & 0x00FF00FF;
    const g = ((p & 0x0000FF00) * keep >> 8) & 0x0000FF00;
    return (p & 0xFF000000) | rb | g;
}

test "everything outside is dimmed, the inside stays" {
    var px: [20 * 20]u32 = @splat(0xFFFFFFFF);
    var c = Canvas.init(&px, 20, 20);
    const s = Shape{ .tool = .spotlight, .color = 0, .thickness = 1, .p0 = .{ .x = 5, .y = 5 }, .p1 = .{ .x = 15, .y = 15 }, .number = 50 };
    draw(&c, &s, .{});
    try std.testing.expectEqual(@as(u32, 0xFFFFFFFF), px[10 * 20 + 10]);
    try std.testing.expectEqual(@as(u32, 0xFFFFFFFF), px[5 * 20 + 5]);
    const out = px[0] & 0xFF;
    try std.testing.expect(out > 110 and out < 140);
    try std.testing.expectEqual(px[0], px[19 * 20 + 19]);
}

test "an ellipse spotlight dims its corners" {
    var px: [20 * 20]u32 = @splat(0xFFFFFFFF);
    var c = Canvas.init(&px, 20, 20);
    const s = Shape{ .tool = .spotlight, .color = 0, .thickness = 1, .p0 = .{ .x = 0, .y = 0 }, .p1 = .{ .x = 20, .y = 20 }, .filled = true };
    draw(&c, &s, .{});
    try std.testing.expectEqual(@as(u32, 0xFFFFFFFF), px[10 * 20 + 10]);
    try std.testing.expect(px[0] & 0xFF < 200);
}

test "only the edge is hit" {
    const s = Shape{ .tool = .spotlight, .color = 0, .thickness = 1, .p0 = .{ .x = 0, .y = 0 }, .p1 = .{ .x = 100, .y = 100 } };
    try std.testing.expect(hitTest(&s, .{ .x = 1, .y = 50 }, 2));
    try std.testing.expect(!hitTest(&s, .{ .x = 50, .y = 50 }, 2));
    try std.testing.expect(!hitTest(&s, .{ .x = 150, .y = 50 }, 2));
}

test "partial spotlight repaints match a fresh per-pixel render on both buffers" {
    const w = 67;
    const h = 47;
    const screen: Rect = .ofSize(w, h);
    const bg = 0x7FE23A99;
    var buffers: [2][w * h]u32 = @splat(@splat(bg));
    var previous: [2]?Preview = .{ null, null };
    var rng = std.Random.DefaultPrng.init(12345);
    const rand = rng.random();
    for (0..220) |step| {
        const i = step % 2;
        const spot: ?Preview = if (step % 19 == 0) null else .{
            .r = .{
                .x = rand.intRangeAtMost(i32, -40, 75),
                .y = rand.intRangeAtMost(i32, -20, 50),
                .w = rand.intRangeAtMost(i32, 0, 100),
                .h = rand.intRangeAtMost(i32, 0, 80),
            },
            .alpha = if (step % 11 == 0) 190 else 140,
            .ellipse = step % 8 < 4,
        };
        var dirty: RectList = .{};
        Preview.damage(previous[i], spot, screen, &dirty);
        previous[i] = spot;
        // A chrome overlay may touch pixels the shape itself also changed.
        dirty.add(.{ .x = 17, .y = 6, .w = 31, .h = 23 });
        for (dirty.slice()) |r| {
            for (@intCast(r.y)..@intCast(r.bottom())) |y|
                @memset(buffers[i][y * w + @as(usize, @intCast(r.x)) ..][0..@intCast(r.w)], bg);
            if (spot) |s| s.paint(&buffers[i], w, r);
        }
        for (&buffers[i], 0..) |got, j| {
            const x: i32 = @intCast(j % w);
            const y: i32 = @intCast(j / w);
            const expected = if (spot) |s| blk: {
                var cov: f64 = 0;
                if (s.ellipse and s.r.expand(1).contains(x, y)) cov = coverage(s.r, x, y);
                if (!s.ellipse and s.r.contains(x, y)) cov = 1;
                break :blk darken(bg, @intFromFloat(@round(@as(f64, @floatFromInt(s.alpha)) * (1 - cov))));
            } else bg;
            try std.testing.expectEqual(expected, got);
        }
    }
}

test "a small rectangular resize only damages the exposed strip" {
    const old: Preview = .{ .r = .{ .x = 150, .y = 150, .w = 2000, .h = 1600 }, .alpha = 140, .ellipse = false };
    var new = old;
    new.r.w += 5;
    var dirty: RectList = .{};
    Preview.damage(old, new, .ofSize(3840, 2160), &dirty);
    try std.testing.expectEqual(8000, dirty.area());
}
