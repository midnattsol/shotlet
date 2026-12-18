//! Exercise the native editor adapter and timed capture without requesting
//! desktop permission or putting anything on the system clipboard.
const std = @import("std");
const ui = @import("ui/capture_editor.zig");
const png = @import("gfx/png.zig");
const session = @import("platform/host/session.zig");
const sys = @import("platform/api.zig").sys;
const gpa = std.heap.smp_allocator;

const Page = struct {
    width: u32 = 160,
    height: u32 = 100,
    pixels: [16000]u32 = undefined,
    top: u32 = 0,
    automatic: bool = false,
    pub fn scroll(self: *Page) !void {
        if (!self.automatic) return error.UnexpectedScroll;
        self.top += 10;
    }
    pub fn next(self: *Page) ![]const u32 {
        for (&self.pixels, 0..) |*p, i| {
            const y = self.top + @as(u32, @intCast(i / 160));
            p.* = 0xff000000 | ((y *% 373333 +% @as(u32, @intCast(i % 160))) & 0xffffff);
        }
        if (!self.automatic) self.top += 10;
        return &self.pixels;
    }
};

pub fn main(init: std.process.Init) !void {
    sys.io = init.io;
    try checkScrollPreview();
    sys.executable_path = init.environ_map.get("PATH") orelse "";
    var img = png.Image{ .width = 640, .height = 400, .pixels = try gpa.alloc(u32, 640 * 400) };
    defer img.deinit(gpa);
    @memset(img.pixels, 0xffffffff);
    var recent = @import("platform/host/history.zig").Session{ .enabled = true, .editable = true };
    defer recent.deinit(gpa);
    {
        var ed = try ui.Editor.init(gpa, &img, 1024, 768, 120, .annotate, &recent);
        defer ed.deinit();
        ed.key(.{ .code = .a, .char = 'a', .ctrl = false, .shift = false, .pressed = true });
        ed.press(.{ .x = 280, .y = 180 });
        ed.move(.{ .x = 480, .y = 300 });
        ed.release(.{ .x = 480, .y = 300 });
        ed.paint();
        if (ed.core.doc.shapes.items.len != 1) return error.DrawingFailed;
        ed.key(.{ .code = .z, .ctrl = true, .shift = false, .pressed = true });
        if (ed.core.doc.shapes.items.len != 0) return error.UndoFailed;
        ed.key(.{ .code = .z, .ctrl = true, .shift = true, .pressed = true });
        ed.key(.{ .code = .s, .ctrl = true, .shift = false, .pressed = true });
        if (!try ed.finish() or img.width != 640 or img.height != 400 or std.mem.allEqual(u32, img.pixels, 0xffffffff)) return error.BadExport;
    }
    {
        recent.document = try @import("app/annot.zig").parse(gpa, recent.serialized orelse return error.MissingDocument);
        var pristine = try png.decode(gpa, recent.source orelse return error.MissingSource);
        defer pristine.deinit(gpa);
        if (!std.mem.allEqual(u32, pristine.pixels, 0xffffffff)) return error.BadSource;
        var ed = try ui.Editor.init(gpa, &pristine, 1024, 768, 120, .annotate, &recent);
        defer ed.deinit();
        if (ed.core.doc.shapes.items.len != 1) return error.BadDocument;
    }
    {
        var ed = try ui.Editor.init(gpa, &img, 1920, 1280, 240, .region, null);
        defer ed.deinit();
        if (ed.core.doc.sel != null or ed.core.panes[0].scale120 != 240) return error.BadScale;
        ed.press(.{ .x = 720, .y = 460 });
        ed.move(.{ .x = 980, .y = 630 });
        ed.release(.{ .x = 980, .y = 630 });
        if (ed.result != .save) return error.MissingRegion;
        const area = ed.core.doc.sel orelse return error.MissingSelection;
        try ed.makePin();
        if (ed.w != area.w or ed.h != area.h or ed.pixels.len != ed.w * ed.h) return error.BadPin;
    }
    try @import("platform/host/history.zig").init(init.arena.allocator(), init.environ_map);
    for ([_][:0]const u8{ "scroll", "auto", "gif", "mp4", "audio" }) |mode| {
        const automatic = std.mem.eql(u8, mode, "auto");
        const scroll = automatic or std.mem.eql(u8, mode, "scroll");
        const mp4 = std.mem.eql(u8, mode, "mp4");
        const audio = std.mem.eql(u8, mode, "audio");
        if (audio and @import("builtin").os.tag != .linux) continue;
        if ((mp4 or audio) and init.environ_map.get("CHECK_MP4") == null) continue;
        var page = Page{ .automatic = automatic };
        const file = try std.Io.Dir.cwd().createFile(init.io, mode, .{ .exclusive = true });
        defer file.close(init.io);
        const cmd = if (scroll) &session.scroll else &session.record;
        const parsed = try @import("cli/parse.zig").forCommand(init.arena.allocator(), cmd, if (automatic) &.{ "--seconds", "1", "--auto" } else if (scroll) &.{ "--seconds", "1" } else if (audio) &.{ "--mp4", "--mic-device", "sine=frequency=440:sample_rate=48000:duration=1", "--seconds", "1" } else &.{ "--format", mode, "--seconds", "1" });
        if (try session.sample(gpa, init.io, parsed.run, file, &page, false)) |out| {
            defer gpa.free(out.pixels);
            if (automatic and page.top == 0) return error.NoAutoScroll;
            if (!scroll or out.width != page.width or out.height <= page.height) return error.BadStitch;
        } else if (scroll) return error.MissingImage;
    }
}

fn checkScrollPreview() !void {
    const scrolling = @import("platform/host/scroll.zig");
    const Rect = @import("geom.zig").Rect;
    for ([_]Rect{
        .{ .x = 0, .y = 0, .w = 500, .h = 900 },
        .{ .x = 780, .y = 0, .w = 500, .h = 900 },
        .{ .x = 0, .y = 0, .w = 1280, .h = 400 },
        .{ .x = 0, .y = 510, .w = 1280, .h = 390 },
    }) |area| {
        const pos = scrolling.place(area, 1280, 900, 180) orelse return error.MissingPanel;
        if (Rect.intersect(area, pos.rect) != null or !std.meta.eql(pos.rect, pos.rect.clip(1280, 900).?)) return error.ContaminatedRegion;
    }
    if (scrolling.place(.ofSize(1280, 900), 1280, 900, 120) != null) return error.ContaminatedRegion;
    var page = Page{ .automatic = true };
    var track = try scrolling.Track.init(gpa, &page, true, 0);
    defer track.page.deinit();
    page.top = 40;
    if (try track.step(&page, 100) != .added) return error.BadScroll;
    page.top = 600;
    for (0..5) |i| if (try track.step(&page, @intCast(500 + i * 300)) != .miss or page.top != 600) return error.ScrolledPastGap;
    page.top = 70;
    if (try track.step(&page, 2500) != .added or track.page.totalHeight() != 170) return error.BadRecovery;
    for (0..170) |i| if (track.page.row(@intCast(i))[0] != (0xff000000 | ((@as(u32, @intCast(i)) *% 373333) & 0xffffff))) return error.BadRow;
}
