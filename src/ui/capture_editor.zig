//! Translate native window events to the shared editor. The display
//! buffer is separate from the full-resolution document and export.
const std = @import("std");
const png = @import("../gfx/png.zig");
const text = @import("../gfx/text.zig");
const Core = @import("editor.zig").Editor;
const render = @import("editor/render.zig");
const window = @import("../platform/api.zig").window;
const Point = @import("shapes.zig").Point;
pub const Key = window.Key;

pub const Editor = struct {
    core: *Core,
    recent: ?*@import("../platform/host/history.zig").Session,
    image: *png.Image,
    w: u32,
    h: u32,
    pixels: []u32,
    result: enum { editing, save, cancel } = .editing,
    failure: ?anyerror = null,
    held: bool = false,
    pinned: bool = false,
    selecting: bool = false,
    preview_space: bool = false,
    save_path: ?[]u8 = null,
    dialog_open: bool = false,

    fn dimension(content: u32, padding: u32, minimum: u32, limit: u32, k: f64) u32 {
        const px = @import("scale.zig").px;
        const ideal = content + @as(u32, @intCast(px(padding, k)));
        return std.math.clamp(ideal, @min(@as(u32, @intCast(px(minimum, k))), limit), limit);
    }

    pub fn init(gpa: std.mem.Allocator, image: *png.Image, max_w: u32, max_h: u32, scale120: u32, mode: @import("../platform/api/capture.zig").Mode, recent: ?*@import("../platform/host/history.zig").Session) !Editor {
        const scale = @import("scale.zig");
        const k = scale.of(scale120);
        if (max_w < scale.px(480, k) or max_h < scale.px(180, k)) return error.ScreenTooSmall;
        const w = dimension(image.width, 48, 960, max_w, k);
        const h = dimension(image.height, 156, 560, max_h, k);
        const win = try gpa.create(window.Window);
        errdefer gpa.destroy(win);
        const pixels = try gpa.alloc(u32, @as(usize, w) * h);
        errdefer gpa.free(pixels);
        const frame: window.Surface = .{
            .width = w,
            .height = h,
            .scale120 = scale120,
            .logical_w = @intCast(scale.toLogical(@floatFromInt(w), k)),
            .logical_h = @intCast(scale.toLogical(@floatFromInt(h), k)),
            .alive = true,
            .configured = true,
        };
        win.* = .{ .alloc = gpa, .pixels = pixels, .width = w, .height = h, .surfaces = .{frame} };
        const core = try gpa.create(Core);
        errdefer gpa.destroy(core);
        text.init(gpa);
        errdefer text.deinit();
        core.* = Core.init(gpa, win, image);
        errdefer core.deinit();
        core.applySettings(&@import("../platform/host/settings.zig").current);
        core.keep_alpha = true;
        core.opening.phase = .ready;
        if (mode == .annotate or mode == .pin) core.doc.sel = core.doc.imageRect();
        if (recent) |r| if (r.document) |*doc| try core.restore(doc);
        try core.handle(.{ .resize = .{ .w = w, .h = h } });
        core.tools.text_capture = mode == .text;
        try render.renderFrame(core);
        return .{ .core = core, .selecting = mode == .region, .recent = recent, .image = image, .w = w, .h = h, .pixels = pixels };
    }
    pub fn deinit(self: *Editor) void {
        const win = self.core.win;
        const gpa = win.alloc;
        if (self.save_path) |path| gpa.free(path);
        self.core.deinit();
        gpa.destroy(self.core);
        gpa.free(win.pixels);
        gpa.destroy(win);
        text.deinit();
    }
    pub fn finish(self: *Editor) !bool {
        if (self.failure) |err| return err;
        const copied = self.core.action == .copied and self.core.win.copied_image and self.recent != null and self.recent.?.enabled;
        if (self.result != .save and !copied) return false;
        try self.core.settle();
        const out = try @import("tools/mod.zig").exportPixels(self.core);
        if (self.recent) |r| if (r.editable) r.prepare(self.core) catch |err| std.log.warn("Keeping flattened history ({t})", .{err});
        self.image.deinit(self.core.alloc);
        self.image.* = .{ .width = out.width, .height = out.height, .pixels = out.pixels };
        if (copied) {
            const gpa = self.core.alloc;
            const bytes = try png.encodeWith(gpa, out.pixels, out.width, out.height, .{ .alpha = .auto });
            defer gpa.free(bytes);
            try @import("../platform/host/history.zig").remember(gpa, self.image.*, bytes, "", self.recent.?);
            return false;
        }
        return true;
    }
    pub fn makePin(self: *Editor) !void {
        const resample = @import("../gfx/resample.zig");
        try self.core.settle();
        const out = try @import("tools/mod.zig").exportPixels(self.core);
        defer self.core.alloc.free(out.pixels);
        const fit = resample.fit(out.width, out.height, @min(out.width, self.w), @min(out.height, self.h), .contain);
        self.w = fit.w;
        self.h = fit.h;
        self.pixels = self.core.win.pixels[0 .. @as(usize, self.w) * self.h];
        try resample.scale(self.core.alloc, out.pixels, out.width, out.height, self.pixels, self.w, self.h);
        for (self.pixels) |*px| px.* = @import("../gfx/render.zig").Canvas.blendPixel(0xff303641, px.*);
        self.pinned = true;
        self.held = false;
        self.core.win.cursor = .arrow;
        self.core.needs_render = false;
        self.result = .editing;
    }
    pub fn close(self: *Editor) void {
        if (self.pinned) {
            self.result = .cancel;
            return;
        }
        @import("editor/discard.zig").close(self.core);
        if (!self.core.running) self.result = .cancel;
    }
    fn chooseFile(self: *Editor) !void {
        self.dialog_open = true;
        defer self.dialog_open = false;
        const path = try self.core.win.chooseSavePath();
        if (path) |dest| {
            const io = @import("../platform/api.zig").sys.io;
            std.Io.Dir.cwd().access(io, dest, .{}) catch |err| {
                if (err == error.FileNotFound) {
                    self.save_path = dest;
                    self.result = .save;
                    return;
                }
            };
            self.core.alloc.free(dest);
            self.core.tools.toast.show(.problem, "Choose a new file name", 3000);
        }
        self.core.running = true;
        self.core.needs_render = true;
    }
    pub fn event(self: *Editor, e: window.InputEvent) void {
        if (self.result != .editing or self.dialog_open) return;
        if (self.pinned) {
            if (e == .key and e.key.pressed and e.key.code == .escape) self.result = .cancel;
            return;
        }
        self.core.handle(e) catch |err| {
            self.failure = err;
            self.result = .cancel;
            return;
        };
        if (!self.core.running and self.core.action == .save_as) {
            self.chooseFile() catch |err| {
                self.failure = err;
                self.result = .cancel;
            };
            return;
        }
        if (!self.core.running) self.result = if (self.core.action.exports()) .save else .cancel;
    }
    pub fn surface(self: *Editor) *window.Window {
        return self.core.win;
    }
    pub fn dirty(self: *Editor) bool {
        return self.core.needs_render;
    }
    pub fn tick(self: *Editor) u32 {
        if (self.pinned or self.dialog_open) return 1000;
        return @intCast(@max(1, @import("editor/session.zig").waitMs(self.core, @import("../platform/api.zig").sys.monoMs(), false)));
    }
    pub fn paint(self: *Editor) void {
        self.event(.frame_done);
    }
    pub fn dragging(self: *Editor) bool {
        return self.held;
    }
    pub fn cancelDrag(self: *Editor) void {
        self.held = false;
        self.key(.{ .pressed = true, .code = .escape, .ctrl = false, .shift = false });
    }
    pub fn button(self: *Editor, p: Point, b: window.Button, down: bool) void {
        if (self.selecting and b != .left) return;
        self.held = down;
        self.event(.{ .pointer_button = .{ .x = @floatFromInt(p.x), .y = @floatFromInt(p.y), .button = b, .pressed = down } });
        if (self.selecting and !down and self.result == .editing) {
            const r = self.core.doc.sel orelse return;
            if (self.preview_space and (r.h < 8 or @import("../platform/host/scroll.zig").place(r, @intCast(self.image.width), @intCast(self.image.height), self.core.win.surfaces[0].scale120) == null)) {
                self.core.doc.sel = null;
                self.core.tools.toast.show(.problem, if (r.h < 8) "Select a taller area" else "Leave room beside the area for the preview", 3500);
                self.core.needs_render = true;
                return;
            }
            self.result = .save;
        }
    }
    pub fn press(self: *Editor, p: Point) void {
        self.button(p, .left, true);
    }
    pub fn release(self: *Editor, p: Point) void {
        self.button(p, .left, false);
    }
    pub fn move(self: *Editor, p: Point) void {
        self.event(.{ .pointer_motion = .{ .x = @floatFromInt(p.x), .y = @floatFromInt(p.y) } });
    }
    pub fn key(self: *Editor, k: Key) void {
        if (self.selecting) {
            if (k.pressed and k.code == .escape) self.result = .cancel;
            return;
        }
        self.core.win.ctrl = k.ctrl;
        self.core.win.alt = k.alt;
        self.core.win.shift = k.shift;
        self.event(.{ .key = k });
    }
};

pub fn typed(k: *Key, s: []const u8) void {
    if (s.len == 0 or s.len > k.text_buf.len or s[0] < 32 or s[0] == 127) return;
    const n = std.unicode.utf8ByteSequenceLength(s[0]) catch return;
    if (n > s.len) return;
    const cp = std.unicode.utf8Decode(s[0..n]) catch return;
    if (cp >= 0xf700 and cp <= 0xf8ff) return;
    k.char = cp;
    if (!k.pressed or k.ctrl) return;
    @memcpy(k.text_buf[0..s.len], s);
    k.text_len = @intCast(s.len);
}
