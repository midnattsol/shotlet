//! Shared scroll controller for the native windows. The preview reads the
//! last accepted rows from the stitcher. Never sample through the panel.
const std = @import("std");
const stitch = @import("../../app/scroll/stitch.zig");
const hud = @import("../../ui/scroll_hud.zig");
const theme = @import("../../ui/theme.zig");
const scale = @import("../../ui/scale.zig");
const text = @import("../../gfx/text.zig");
const png = @import("../../gfx/png.zig");
const window = @import("window.zig");
const sys = @import("sys.zig");
const native = @import("../api/capture.zig").native;
const Rect = window.Rect;
const Point = @import("../../geom.zig").Point;

pub const Track = struct {
    page: stitch.Stitcher,
    auto: bool,
    wheel_at: i64,
    still: u8 = 0,
    misses: u32 = 0,

    pub fn init(gpa: std.mem.Allocator, src: anytype, auto: bool, now: i64) !Track {
        const first = stitch.Frame{ .pixels = try src.next(), .width = src.width, .height = src.height };
        return .{ .auto = auto, .wheel_at = now + 300, .page = try stitch.Stitcher.init(gpa, first, @min(png.max_side, png.max_pixels / src.width)) };
    }

    pub fn result(self: *Track) !png.Image {
        const out = try self.page.result();
        return .{ .width = out.width, .height = out.height, .pixels = @constCast(out.pixels) };
    }

    pub const State = enum { idle, added, full, miss, end, waiting, modifiers, manual };

    pub fn step(self: *Track, src: anytype, now: i64) !State {
        // Sample before injecting the next event. A late repaint or a jump
        // must never trigger more wheel events while alignment is lost.
        const pixels = try src.next();
        switch (try self.page.push(.{ .pixels = pixels, .width = src.width, .height = src.height })) {
            .full => return .full,
            .appended => {
                self.misses = 0;
                self.still = 0;
                self.wheel_at = @max(self.wheel_at, now + 90);
                return .added;
            },
            .no_overlap => {
                self.misses +|= 1;
                return .miss;
            },
            .unchanged => self.misses = 0,
        }
        if (!self.auto or now < self.wheel_at) return .idle;
        if (self.still >= 4) return .end;
        if (comptime @hasDecl(@TypeOf(src.*), "scroll")) {
            src.scroll() catch |err| switch (@as(anyerror, err)) {
                error.PointerOutsideRegion => return .waiting,
                error.ReleaseModifiers => return .modifiers,
                error.CheckAccessibilityPermission, error.NoEventAPI, error.ScrollFailed => {
                    self.auto = false;
                    return .manual;
                },
                else => return err,
            };
        } else return error.AutoScrollUnsupported;
        self.wheel_at = now + 300;
        self.still += 1;
        return .idle;
    }
};

const Placement = struct { rect: Rect, scale120: u32 };
pub fn place(area: Rect, sw: i32, sh: i32, dpi: u32) ?Placement {
    var factor = dpi;
    while (factor >= 84) : (factor -= 12) {
        const k = scale.of(factor);
        const w = scale.px(hud.width, k);
        const h = scale.px(hud.height, k);
        const gap = scale.px(12, k);
        if (w + 2 * gap > sw or h + 2 * gap > sh) continue;
        const x = std.math.clamp(area.x, gap, sw - w - gap);
        const y = std.math.clamp(area.y, @min(38, sh - h - gap), sh - h - gap);
        const candidates = [_]Point{
            .{ .x = area.right() + gap, .y = y },  .{ .x = area.x - w - gap, .y = y },
            .{ .x = x, .y = area.bottom() + gap }, .{ .x = x, .y = area.y - h - gap },
        };
        for (candidates) |p| {
            if (p.x < 0 or p.y < 0 or p.x + w > sw or p.y + h > sh) continue;
            return .{ .rect = .{ .x = p.x, .y = p.y, .w = w, .h = h }, .scale120 = factor };
        }
    }
    return null;
}

pub fn run(gpa: std.mem.Allocator, src: anytype, auto: bool, fps: u32, seconds: ?i64) !png.Image {
    var host = try native.Window.init();
    defer host.deinit();
    const screen = src.displaySize();
    const pos = place(src.area, screen[0], screen[1], host.scale120) orelse return error.NoPreviewSpace;
    text.init(gpa);
    defer text.deinit();
    var track = try Track.init(gpa, src, auto, sys.monoMs());
    defer track.page.deinit();
    const w: u32 = @intCast(pos.rect.w);
    const h: u32 = @intCast(pos.rect.h);
    const pixels = try gpa.alloc(u32, @as(usize, w) * h);
    defer gpa.free(pixels);
    var win = window.Window{ .alloc = gpa, .width = w, .height = h, .pixels = pixels, .scale120 = pos.scale120, .surfaces = .{.{ .width = w, .height = h, .scale120 = pos.scale120, .logical_w = hud.width, .logical_h = hud.height, .alive = true, .configured = true }} };
    const th = theme.Theme.get(true, null);
    var client = Client(@TypeOf(src)){ .w = w, .h = h, .overlay = pos.rect, .screen_h = screen[1], .pixels = pixels, .track = &track, .src = src, .panel = .{ .win = &win, .th = th, .look = theme.Opaque.of(th) }, .interval = @divTrunc(1000, fps), .until = if (seconds) |n| sys.monoMs() + n * 1000 else null };
    defer client.panel.deinit();
    client.panel.updatePage(&track.page);
    client.running();
    try client.panel.draw();
    try host.show(&client);
    if (client.failure) |err| return err;
    if (client.result != .save) return error.Cancelled;
    return track.result();
}

fn Client(comptime Source: type) type {
    return struct {
        const Self = @This();
        w: u32,
        h: u32,
        overlay: Rect,
        screen_h: i32,
        pixels: []u32,
        src: Source,
        track: *Track,
        panel: hud.Hud,
        pinned: bool = false,
        held: bool = false,
        result: enum { editing, save, cancel } = .editing,
        interval: u32,
        until: ?i64,
        next: i64 = 0,
        failure: ?anyerror = null,
        last: Track.State = .idle,

        fn running(self: *Self) void {
            self.panel.show(.running, if (self.track.auto) "Auto scroll" else "Scroll down slowly", "Finish when ready", self.track.page.totalHeight());
        }
        pub fn tick(self: *Self) u32 {
            const now = sys.monoMs();
            if (self.until) |end| if (now >= end) {
                self.result = .save;
                return 1;
            };
            if (self.panel.phase == .paused or self.panel.phase == .failed) return 150;
            if (now < self.next) return @intCast(self.next - now);
            self.next = now + self.interval;
            const state = self.track.step(self.src, now) catch {
                self.panel.show(.paused, "Capture interrupted", "Finish or try again", self.track.page.totalHeight());
                return 150;
            };
            const total = self.track.page.totalHeight();
            if (state == .added or state == .full) self.panel.updatePage(&self.track.page);
            if (state != self.last or state == .added or state == .miss) {
                switch (state) {
                    .idle, .added => self.running(),
                    .waiting => self.panel.show(.warning, "Move the pointer", "Into the selection", total),
                    .modifiers => self.panel.show(.warning, "Release modifiers", "To resume scrolling", total),
                    .manual => self.panel.show(.warning, "Auto unavailable", "Scroll manually", total),
                    .miss => if (self.track.misses == 2) {
                        self.panel.show(.warning, "Lost overlap", "Scroll back a little", total);
                    },
                    .end => self.panel.show(.paused, if (total > self.src.height) "End of page" else "Page did not move", "Try manual scroll", total),
                    .full => self.result = .save,
                }
            }
            self.last = state;
            return @intCast(@max(1, self.next - sys.monoMs()));
        }
        pub fn surface(self: *Self) *window.Window {
            return self.panel.win;
        }
        pub fn dirty(self: *Self) bool {
            return self.panel.dirty;
        }
        pub fn paint(self: *Self) void {
            self.panel.draw() catch |err| {
                self.failure = err;
                self.close();
            };
        }
        pub fn close(self: *Self) void {
            self.result = .cancel;
        }
        pub fn dragging(self: *Self) bool {
            return self.held;
        }
        pub fn cancelDrag(self: *Self) void {
            self.held = false;
            self.panel.pressed = .{};
        }
        pub fn event(self: *Self, e: window.InputEvent) void {
            if (self.panel.handle(e)) |act| switch (act) {
                .cancel => self.close(),
                .finish => self.result = .save,
                .@"continue" => {
                    self.track.auto = false;
                    self.running();
                },
            };
        }
        pub fn move(self: *Self, p: Point) void {
            self.event(.{ .pointer_motion = .{ .x = @floatFromInt(p.x), .y = @floatFromInt(p.y) } });
        }
        pub fn button(self: *Self, p: Point, b: window.Button, down: bool) void {
            self.held = down;
            self.event(.{ .pointer_button = .{ .x = @floatFromInt(p.x), .y = @floatFromInt(p.y), .button = b, .pressed = down } });
        }
        pub fn key(self: *Self, k: window.Key) void {
            self.event(.{ .key = k });
        }
    };
}
