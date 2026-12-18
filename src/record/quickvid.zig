//! `shotlet quick-video ROOT ID`: the floating thumbnail of a finished
//! recording, in the bottom corner the screenshot thumbnail uses
//! (quick_access_corner: a layer-shell surface, or a "shotlet:quick:..."
//! window the GNOME Shell extension places). Hovering plays the filmstrip; Copy puts the file on
//! the clipboard (text/uri-list, and the video itself as video/mp4 or
//! image/gif); Save as… copies it elsewhere, and the card goes (Alt held
//! keeps it); the scissors open the trim window; dragging it drops the
//! file into another app; a right-click opens its menu, with Show in
//! Files. It fades in and stays until closed or saved: a recording is
//! not glanced at like a screenshot.

const std = @import("std");
const log = std.log.scoped(.quick_video);
const uri_mod = @import("../uri.zig");
const desktop = @import("../platform/api.zig").desktop;
const env_mod = @import("../app/env.zig");
const history = @import("../app/history.zig");
const relaunch = @import("../app/relaunch.zig");
const sys = @import("../platform/api.zig").sys;
const png = @import("../gfx/png.zig");
const text = @import("../gfx/text.zig");
const window = @import("../platform/api.zig").window;
const fui = @import("../ui/floatui.zig");
const floatwin = @import("../ui/floatwin.zig");
const motion = @import("../ui/motion.zig");
const press = @import("../ui/press.zig");
const scale = @import("../ui/scale.zig");
const theme = @import("../ui/theme.zig");
const notice_mod = @import("../ui/notice.zig");
const Notice = notice_mod.Notice;
const focus = @import("../ui/focus.zig");
const deliver = @import("../app/deliver.zig");
const config = @import("../app/config.zig");
const card = @import("../ui/recui/vidcard.zig");
const keepvid = @import("keepvid.zig");
const files = @import("files.zig");
const Env = env_mod.Env;

const frame_ms = 160;

const Quick = struct {
    gpa: std.mem.Allocator,
    env: Env,
    win: window.Window,
    root: []const u8,
    id: []const u8,
    info: keepvid.Info,
    thumb: png.Image,
    strip: ?png.Image,
    strip_n: u32 = 0,
    pic_buf: []u32 = &.{},
    /// the desktop's appearance (motion.enabled follows it too)
    th: theme.Theme,
    hover: ?card.Control = null,
    /// the left button held on a control (a click is its release there)
    press: press.Press(card.Control) = .{},
    /// fading in from the first frame, out once closed
    life: motion.Life = .{},
    /// "Copied", "Saved" over the card for a moment
    notice: Notice = .{},
    play_from: i64 = 0,
    /// the strip picture shown last (a new one is a new frame)
    shown_pic: ?u32 = null,
    /// fading at the last tick (one more frame shows the end)
    fading: bool = false,
    dirty: bool = true,
    drag: fui.DragOut = .{},
    done: bool = false,
    /// the right-click menu is open
    menu: bool = false,
    /// a layer surface (keyboard only while the pointer is over it)
    layer: bool = false,
    /// saved: when it goes (monotonic ms), 0 while it stays
    end_at: i64 = 0,
    /// where Save as… put it last (owned), for Show in Files
    saved: ?[]u8 = null,
    /// in the bottom-right corner, else the bottom-left
    /// (quick_access_corner, as the screenshot thumbnail)
    right: bool = true,

    fn factor(self: *const Quick) f64 {
        return scale.of(self.win.scale120);
    }

    /// What is under a pointer at x, y (buffer pixels).
    fn hitAt(self: *const Quick, x: f64, y: f64) ?card.Control {
        const k = self.factor();
        return card.hit(scale.toLogical(x, k), scale.toLogical(y, k), self.menu);
    }

    /// The picture to show now: a strip picture while hovered.
    fn picture(self: *const Quick, now: i64) struct { px: []const u32, w: u32, h: u32 } {
        if (self.stripAt(now)) |i| if (self.strip) |s| {
            const pw = s.width / self.strip_n;
            return .{ .px = stripPic(s, pw, i, self.pic_buf), .w = pw, .h = s.height };
        };
        return .{ .px = self.thumb.pixels, .w = self.thumb.width, .h = self.thumb.height };
    }

    /// The strip picture playing at `now` (hovered), else null.
    fn stripAt(self: *const Quick, now: i64) ?u32 {
        if (self.hover == null or self.menu or self.pic_buf.len == 0) return null;
        return @intCast(@mod(@divTrunc(now - self.play_from, frame_ms), self.strip_n));
    }

    // A portrait frame can be taller than 256 px. Allocate exactly one
    // full frame and fall back to the poster on inconsistent metadata.
    fn frameSize(width: u32, height: u32, n: u32) usize {
        if (n <= 1 or width % n != 0) return 0;
        return @as(usize, width / n) * height;
    }

    fn stripPic(s: png.Image, pw: u32, i: u32, buf: []u32) []const u32 {
        for (0..s.height) |y| {
            @memcpy(buf[y * pw ..][0..pw], s.pixels[y * s.width + i * pw ..][0..pw]);
        }
        return buf;
    }

    fn nextWakeMs(self: *const Quick, now: i64) i32 {
        if (self.dirty or self.life.busy(now)) return 16;
        var wait: i64 = 1000;
        if (self.stripAt(now) != null) wait = frame_ms - @mod(now - self.play_from, frame_ms);
        if (self.notice.left(now)) |left| wait = @min(wait, left);
        if (self.end_at != 0) wait = @min(wait, self.end_at - now);
        return @intCast(@max(1, wait));
    }

    fn render(self: *Quick) !void {
        const now = sys.monoMs();
        // the strip plays while hovered: a frame when its picture changes
        const at = self.stripAt(now);
        if (!std.meta.eql(at, self.shown_pic)) self.dirty = true;
        if (!self.dirty or !floatwin.canDraw(&self.win)) return;
        self.dirty = false;
        self.shown_pic = at;
        const px = try self.win.backBuffer();
        @memset(px, 0);
        const pic = self.picture(now);
        self.life.start(now);
        var alpha = self.life.alpha(now);
        if (self.drag.active) alpha = @min(alpha, 0.5);
        card.paint(self.gpa, px, self.win.width, self.win.height, self.factor(), &.{
            .pic = pic.px,
            .pic_w = pic.w,
            .pic_h = pic.h,
            .duration_ms = self.info.duration_ms,
            .gif = self.info.format == .gif,
            .hover = self.hover,
            .hovered = self.hover != null,
            .notice = &self.notice,
            .now = now,
            .menu = self.menu,
            .alpha = alpha,
            .th = self.th,
        });
        try floatwin.presentStraight(&self.win, px);
    }

    fn say(self: *Quick, s: []const u8) void {
        self.notice.show(s, sys.monoMs(), notice_mod.word_ms);
        self.dirty = true;
    }

    fn onEvent(self: *Quick, ev: window.InputEvent) void {
        switch (ev) {
            // (not on frame_done: a frame only when something changed)
            .resize => self.dirty = true,
            .close => self.done = true,
            .pointer_motion => |m| {
                if (self.layer) self.win.setLayerKeyboard(0, if (self.win.pointer_in) .on_demand else .none) catch {};
                const h = self.hitAt(m.x, m.y);
                if (h != null and self.hover == null) self.play_from = sys.monoMs();
                if (h != self.hover) self.dirty = true;
                self.hover = h;
                if (self.press.held() == .body and !self.menu and !self.drag.active and self.press.dragged(m.x, m.y, self.factor())) {
                    self.press.cancel();
                    self.startDrag() catch |err| log.warn("drag failed: {t}", .{err});
                }
                self.win.setCursor(self.cursor()) catch {};
            },
            .pointer_button => |b| if (b.button == .right and b.pressed) {
                self.press.cancel();
                if (self.hitAt(b.x, b.y) != null) self.menu = !self.menu;
                // the rows take the place of the buttons under the pointer
                self.hover = self.hitAt(b.x, b.y);
                self.dirty = true;
                self.win.setCursor(self.cursor()) catch {};
            } else if (b.button == .left) {
                const h = self.hitAt(b.x, b.y);
                if (b.pressed) {
                    self.press.down(h, b.x, b.y);
                } else if (self.press.up(h)) |t| self.act(t);
                self.win.setCursor(self.cursor()) catch {};
            },
            // as on the screenshot thumbnail (quick/input.zig): only while
            // the pointer is over a layer surface
            .key => |k| if (k.pressed and (!self.layer or self.win.pointer_in)) self.onKey(k),
            else => {},
        }
    }

    /// Esc closes the menu, else the card; Ctrl+C copies, Ctrl+S saves
    /// as, as on the screenshot thumbnail.
    fn onKey(self: *Quick, k: window.Key) void {
        if (k.ctrl) return switch (k.code) {
            .c => self.act(.copy),
            .s => self.act(.save_as),
            else => {},
        };
        if (!self.menu) {
            if (focus.action(k, .none) == .close) self.act(.close);
            return;
        }
        const a = focus.action(k, .all) orelse return;
        self.dirty = true;
        const row = for (card.menu_items, 0..) |item, i| {
            if (self.hover == item.control) break i;
        } else null;
        switch (a) {
            .close => self.menu = false,
            .activate => if (row) |i| self.act(card.menu_items[i].control),
            .next, .prev => {
                const i = focus.cycle(card.menu_items.len, row, if (a == .next) .next else .prev).?;
                self.hover = card.menu_items[i].control;
            },
        }
    }

    /// The hand over the picture, which drags the file out (closed while
    /// pressed); the arrow over the buttons.
    fn cursor(self: *const Quick) window.Cursor {
        if (self.hover != .body or self.menu) return .arrow;
        return window.Cursor.hand(self.press.held() == .body);
    }

    fn act(self: *Quick, c: card.Control) void {
        self.actInner(c) catch |err| {
            log.warn("{t} failed: {t}", .{ c, err });
            self.say("Failed");
        };
    }

    fn actInner(self: *Quick, c: card.Control) !void {
        self.menu = false;
        self.dirty = true;
        switch (c) {
            .close => self.life.leave(sys.monoMs()),
            .copy => {
                try files.copyToClipboard(self.gpa, &self.win, self.info.path);
                log.info("copied {s}", .{self.info.path});
                self.say("Copied");
            },
            .save_as => {
                var bus = try desktop.connect(self.gpa, self.env);
                defer bus.deinit();
                const saved = (try files.saveAs(self.gpa, self.env, &bus, self.info.path)) orelse return;
                defer self.gpa.free(saved);
                log.info("saved to {s}", .{saved});
                self.keepSaved(saved);
            },
            // the file manager takes over: the card goes (it stays, and a
            // problem card says why, when none answered)
            .show_in_files => {
                var bus: ?desktop.Bus = desktop.connect(self.gpa, self.env) catch null;
                defer if (bus) |*b| b.deinit();
                // a recording is written to record_dir or Videos from the
                // start (record/settings.outputDir): saved, never dimmed
                const path = self.saved orelse self.info.path;
                if (deliver.showInFiles(self.gpa, self.env, if (bus) |*b| b else null, path, "quick video")) self.life.leave(sys.monoMs());
            },
            .trim => {
                relaunch.trim(self.env, self.root, self.id);
                self.done = true;
            },
            .body => {},
        }
    }

    /// Saved to `path` (the caller's): "✓ Saved", then the card goes,
    /// unless Alt is held (as CleanShot X's Option).
    fn keepSaved(self: *Quick, path: []const u8) void {
        if (self.saved) |p| self.gpa.free(p);
        self.saved = self.gpa.dupe(u8, path) catch null;
        const now = sys.monoMs();
        if (self.win.alt) {
            log.info("saved, kept open (Alt)", .{});
            return self.notice.showSaved(now, notice_mod.word_ms);
        }
        self.notice.showSaved(now, notice_mod.end_ms);
        self.end_at = now + notice_mod.end_ms;
    }

    fn startDrag(self: *Quick) !void {
        const uri = try uri_mod.fileUriList(self.gpa, self.info.path);
        errdefer self.gpa.free(uri);
        const poster = try history.readFile(self.gpa, self.root, self.id, .thumb);
        errdefer self.gpa.free(poster);
        try self.drag.start(&self.win, poster, uri, null);
        self.dirty = true;
        log.info("dragging {s}", .{self.info.path});
    }

    /// A finished drag closes the thumbnail; a cancelled one keeps it.
    fn checkDrag(self: *Quick) void {
        switch (self.drag.poll(&self.win) orelse return) {
            .finished => self.done = true,
            .cancelled => self.dirty = true,
        }
    }

    fn tick(self: *Quick) void {
        const now = sys.monoMs();
        if (self.end_at != 0 and now >= self.end_at) {
            self.end_at = 0;
            self.life.leave(now);
        }
        // a frame per refresh while fading, and one at its end
        const fading = self.life.busy(now);
        if (fading or self.fading) self.dirty = true;
        self.fading = fading;
        if (self.life.gone(now)) self.done = true;
        if (self.notice.expire(now)) self.dirty = true;
    }

    fn open(self: *Quick) !void {
        var at = floatwin.bottomCorner(self.right, card.windowSize(), 8);
        at.namespace = "shotlet-quick-video";
        self.layer = try floatwin.open(&self.win, at);
        const p = card.pad;
        try self.win.setInputRegion(0, &.{.{ .x = p, .y = p, .w = card.card_w, .h = card.card_h }});
    }
};

fn loadPng(gpa: std.mem.Allocator, root: []const u8, id: []const u8, f: history.File) !png.Image {
    const data = try history.readFile(gpa, root, id, f);
    defer gpa.free(data);
    return png.decode(gpa, data);
}

pub fn run(gpa: std.mem.Allocator, env: Env, root: []const u8, id: []const u8) !void {
    if (!history.Id.valid(id)) return error.BadId;
    const vi = keepvid.read(gpa, root, id) orelse return error.NotARecording;
    defer gpa.free(vi.buf);
    var thumb = try loadPng(gpa, root, id, .thumb);
    defer thumb.deinit(gpa);
    var strip: ?png.Image = loadPng(gpa, root, id, .strip) catch null;
    defer if (strip) |*s| s.deinit(gpa);
    var n_pics: u32 = 0;
    if (vi.info.strip.len > 0) n_pics = @intCast(std.mem.count(u8, vi.info.strip, ",") + 1);
    const size = if (strip) |s| Quick.frameSize(s.width, s.height, n_pics) else 0;
    const frame: []u32 = gpa.alloc(u32, size) catch &.{};
    defer gpa.free(frame);
    text.init(gpa);
    defer text.deinit();
    var q: Quick = .{
        .gpa = gpa,
        .env = env,
        .th = theme.load(gpa, env, 500),
        .win = try window.Window.init(gpa, env),
        .root = root,
        .id = id,
        .info = vi.info,
        .thumb = thumb,
        .strip = strip,
        .strip_n = n_pics,
        .pic_buf = frame,
        .right = config.load(gpa, env.home).quick_access_corner == .right,
    };
    defer q.win.deinit();
    defer if (q.saved) |p| gpa.free(p);
    try q.open();
    log.info("showing {s} ({d} ms)", .{ id, vi.info.duration_ms });
    while (!q.done) {
        try q.win.flush();
        var fds = [_]sys.pollfd{.{ .fd = q.win.pollFd(), .events = sys.POLL.IN, .revents = 0 }};
        _ = try sys.poll(&fds, q.win.pollTimeoutMs(q.nextWakeMs(sys.monoMs())));
        while (try q.win.nextEventTimeout(0)) |ev| q.onEvent(ev);
        q.checkDrag();
        q.tick();
        try q.render();
    }
    q.win.closeWindow();
    if (q.win.hasClipboard()) try q.win.serveClipboard();
}

test "portrait filmstrip uses the entire frame and rejects inconsistent widths" {
    const gpa = std.testing.allocator;
    const n = Quick.frameSize(384, 342, 2);
    try std.testing.expectEqual(192 * 342, n);
    const pixels = try gpa.alloc(u32, 2 * n);
    defer gpa.free(pixels);
    @memset(pixels, 0);
    pixels[pixels.len - 1] = 123;
    const buf = try gpa.alloc(u32, n);
    defer gpa.free(buf);
    const pic = Quick.stripPic(.{ .pixels = pixels, .width = 384, .height = 342 }, 192, 1, buf);
    try std.testing.expectEqual(123, pic[n - 1]);
    try std.testing.expectEqual(0, Quick.frameSize(384, 342, 0));
    try std.testing.expectEqual(0, Quick.frameSize(383, 342, 2));
}
