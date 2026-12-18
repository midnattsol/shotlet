//! Editable history requires separate consent to retain pre-redaction pixels.
const std = @import("std");
const builtin = @import("builtin");
const spec = @import("../../cli/spec.zig");
const history = @import("../../app/history.zig");
const keep = @import("../../app/keep.zig");
const env = @import("../../app/env.zig");
const png = @import("../../gfx/png.zig");
const sys = @import("sys.zig");

const annot = @import("../../app/annot.zig");
pub const editable = spec.Option{ .long = "editable-history", .help = "Keep annotations and original pixels, including content hidden by redactions" };
pub const Session = struct {
    enabled: bool = false,
    editable: bool = false,
    document: ?annot.Doc = null,
    source: ?[]u8 = null,
    serialized: ?[]u8 = null,

    pub fn deinit(self: *Session, gpa: std.mem.Allocator) void {
        if (self.document) |*doc| doc.deinit(gpa);
        if (self.source) |d| gpa.free(d);
        if (self.serialized) |d| gpa.free(d);
    }
    pub fn reopen(self: *Session, gpa: std.mem.Allocator, id: []const u8) !png.Image {
        if (!history.Id.valid(id)) return error.BadHistoryId;
        var buf: [1024]u8 = undefined;
        const dir = try root(&buf);
        const data = history.readFile(gpa, dir, id, .doc) catch |err| switch (err) {
            error.NotFound => return load(gpa, id),
            else => return err,
        };
        defer gpa.free(data);
        const bytes = try history.readFile(gpa, dir, id, .source);
        defer gpa.free(bytes);
        self.document = try annot.parse(gpa, data);
        return png.decode(gpa, bytes);
    }
    pub fn prepare(self: *Session, ed: anytype) !void {
        const crop = keep.sourceCrop(&ed.doc);
        self.serialized = try keep.docRelativeTo(ed.alloc, &ed.doc, crop, ed.beautify);
        self.source = try keep.encodeCrop(ed.alloc, ed.img, crop);
    }
};
pub const option: spec.Option = .{ .long = "history", .help = "Keep a local copy of the saved PNG in Recent captures" };
pub const command: spec.Command = .{ .id = .history, .name = "history", .group = .history, .summary = "List recent PNGs or open one in the editor", .usage = &.{"history [ID | --browse]"}, .options = &.{.{ .long = "browse", .help = "Show recent captures and search their text" }}, .args = &.{.{ .name = "ID", .kind = .string, .help = "Capture ID to open" }} };

pub fn init(arena: std.mem.Allocator, vars: *const std.process.Environ.Map) !void {
    const base = switch (builtin.os.tag) {
        .windows => vars.get("LOCALAPPDATA"),
        .macos => if (vars.get("HOME")) |home| try std.fmt.allocPrint(arena, "{s}/Library/Application Support", .{home}) else null,
        else => vars.get("XDG_STATE_HOME"),
    } orelse return;
    if (std.fs.path.isAbsolute(base)) env.xdg.state_home = base;
}
pub fn root(buf: []u8) ![]const u8 {
    if (env.xdg.state_home == null) return error.NoStateDirectory;
    return history.historyRoot(buf, "");
}
pub fn list(gpa: std.mem.Allocator) !void {
    var buf: [1024]u8 = undefined;
    const entries = try history.list(gpa, try root(&buf));
    defer history.freeList(gpa, entries);
    var line: [128]u8 = undefined;
    for (entries) |e| {
        const row = try std.fmt.bufPrint(&line, "{s}  {d}x{d}\n", .{ e.id.slice(), e.meta.width, e.meta.height });
        try std.Io.File.stdout().writeStreamingAll(sys.io, row);
    }
}
pub fn load(gpa: std.mem.Allocator, id: []const u8) !png.Image {
    if (!history.Id.valid(id)) return error.BadHistoryId;
    var buf: [1024]u8 = undefined;
    const bytes = try history.readFile(gpa, try root(&buf), id, .image);
    defer gpa.free(bytes);
    return png.decode(gpa, bytes);
}
pub fn remember(gpa: std.mem.Allocator, img: png.Image, bytes: []const u8, path: []const u8, session: *const Session) !void {
    if (env.xdg.state_home == null) return error.NoStateDirectory;
    var cfg = @import("settings.zig").current;
    cfg.history = true;
    const kept = try keep.store(gpa, .{ .home = "", .runtime_dir = "", .session = .{} }, &cfg, .{
        .meta = .{ .time_ms = sys.realtimeMs(), .width = img.width, .height = img.height, .saved = path },
        .image_png = bytes,
        .doc = if (session.source != null) session.serialized else null,
        .source_png = session.source,
        .pixels = img.pixels,
        .width = img.width,
        .height = img.height,
    });
    keep.prune(gpa, &cfg, kept.root());
}
