//! Timed capture for native windows. The frame source owns its pixels
//! until the next sample. Stitching and GIF compression use the same
//! implementations as an interactive Linux capture.
const std = @import("std");
const spec = @import("../../cli/spec.zig");
const Parsed = @import("../../cli/parse.zig").Parsed;
const png = @import("../../gfx/png.zig");
const Rect = @import("../../geom.zig").Rect;
const stitch = @import("../../app/scroll/stitch.zig");
const gif = @import("../../encode/gif.zig");
const Pacer = @import("../../record/timeline.zig").Pacer;
const native = @import("../api/capture.zig").native;
const sys = @import("sys.zig");

const prefs = &@import("settings.zig").current;
const control = @import("control.zig");
const common = [_]spec.Option{
    .{ .long = "select", .help = "Drag a rectangle on a frozen display to start capture" },
    .{ .long = "region", .value = "X,Y,W,H", .kind = .rect, .help = "Physical pixels on the primary display" },
    .{ .long = "seconds", .value = "N", .kind = .int, .min = 1, .max = 600, .help = "Duration in seconds", .default = "5" },
    .{ .long = "fps", .value = "N", .kind = .int, .min = 1, .max = 60, .help = "Maximum samples per second (default from settings, 12 for scrolling)" },
};
pub const record: spec.Command = .{
    .id = .record,
    .group = .record,
    .name = "record",
    .summary = "Record the primary display or a region to an MP4 (FFmpeg) or GIF",
    .usage = &.{ "record --pause | --resume | --stop | --discard | --status", "record [--full | --select | --region X,Y,W,H] [--gif | --mp4] [--seconds N] [--fps N] [--out FILE]" },
    .options = &(common ++ [_]spec.Option{
        .{ .long = "mic", .help = "Include the microphone in MP4" },
        .{ .long = "mic-device", .kind = .string, .value = "NAME", .help = "DirectShow microphone name or AVFoundation audio index" },
        .{ .long = "system-audio", .help = "Include desktop audio using a loopback capture device" },
        .{ .long = "loopback-device", .kind = .string, .value = "NAME", .help = "DirectShow loopback device or AVFoundation loopback index" },
        .{ .long = "pause", .help = "Pause recording" },
        .{ .long = "resume", .help = "Resume recording" },
        .{ .long = "stop", .help = "Save the recording now" },
        .{ .long = "discard", .help = "Stop and discard the recording" },
        .{ .long = "status", .help = "Show recording state" },
        .{ .long = "full", .help = "Capture the primary display" },
        .{ .long = "mp4", .help = "Use FFmpeg to encode H.264" },
        .{ .long = "gif", .help = "Use the built-in animated GIF encoder" },
        .{ .long = "format", .kind = .choice, .choices = &.{ "gif", "mp4" }, .value = "FORMAT", .help = "Recording format (mp4 or gif)" },
        .{ .long = "out", .short = 'o', .value = "FILE", .kind = .file, .help = "Create a recording without overwriting existing files", .default = "shotlet.mp4" },
    }),
};
pub const scroll: spec.Command = .{
    .id = .scroll,
    .group = .capture,
    .name = "scroll",
    .summary = "Scroll down manually to stitch overlapping views into a tall PNG",
    .usage = &.{"scroll [--auto] [--select | --region X,Y,W,H] [--seconds N] [--fps N] [--edit] [--out FILE]"},
    .options = &(common ++ [_]spec.Option{
        .{ .long = "auto", .help = "Scroll the window under the pointer until the page stops moving" },
        @import("history.zig").option,
        @import("history.zig").editable,
        .{ .long = "edit", .help = "Open the finished image in the editor" },
        .{ .long = "out", .short = 'o', .value = "FILE", .kind = .file, .help = "Create a PNG without overwriting existing files", .default = "shotlet.png" },
    }),
};

pub fn extension(p: Parsed) ![]const u8 {
    if (p.id() != .record) return "png";
    const format = p.value("format") orelse "";
    const as_gif = p.flag("gif") or std.mem.eql(u8, format, "gif");
    const as_mp4 = p.flag("mp4") or std.mem.eql(u8, format, "mp4");
    if (as_gif and as_mp4) return error.ConflictingFormats;
    if (as_gif and @import("mp4.zig").hasAudio(p)) return error.AudioRequiresMp4;
    if (as_gif) return "gif";
    if (!as_mp4 and std.ascii.endsWithIgnoreCase(p.value("out") orelse "", ".gif")) return "gif";
    if (!as_mp4 and p.value("out") == null and prefs.record.format == .gif) return "gif";
    return "mp4";
}

pub fn run(gpa: std.mem.Allocator, io: std.Io, p: Parsed, file: ?std.Io.File) !?png.Image {
    if (p.id() == .record and @import("mp4.zig").hasAudio(p) and std.mem.eql(u8, try extension(p), "gif")) return error.AudioRequiresMp4;
    if ((p.flag("full") and p.flag("region")) or (p.flag("select") and (p.flag("region") or p.flag("full")))) return error.ConflictingRegions;
    if (native == void) return error.NoDisplayBackend;
    const region: ?Rect = if (p.flag("select")) try @import("../api/capture.zig").selectRegion(gpa, io) else if (p.rect("region")) |a| .{ .x = a[0], .y = a[1], .w = a[2], .h = a[3] } else null;
    if (p.flag("select")) try io.sleep(.fromMilliseconds(180), .awake);
    var src = try native.Frames.init(gpa, region);
    defer src.deinit();
    return sample(gpa, io, p, file, &src, true);
}
pub fn sample(gpa: std.mem.Allocator, io: std.Io, p: Parsed, file: ?std.Io.File, src: anytype, live: bool) !?png.Image {
    const w = src.width;
    const h = src.height;
    const duration = (p.int(i64, "seconds") orelse 5) * std.time.ns_per_s;
    var clock = try control.Clock.init(duration, live and p.id() == .record);
    defer clock.deinit();
    const default_fps: u32 = if (p.id() == .scroll or !live) 12 else if (std.mem.eql(u8, try extension(p), "gif")) prefs.record.gif_fps else prefs.record.fps;
    var pace = Pacer{ .fps = p.int(u32, "fps") orelse default_fps };
    if (std.mem.eql(u8, try extension(p), "mp4")) {
        try @import("mp4.zig").record(io, file orelse return error.NoOutput, src, pace.fps, &clock, p);
        return null;
    }
    const first = try src.next();
    clock.start();
    var enc: ?gif.Encoder = null;
    defer if (enc) |*e| e.deinit();
    var page: ?stitch.Stitcher = null;
    defer if (page) |*s| s.deinit();
    if (p.id() == .record) {
        enc = try gif.Encoder.init(gpa, w, h, .{ .dither = prefs.record.dither }, file orelse return error.NoOutput);
        try enc.?.addFrame(first, w, 0);
    } else {
        page = try stitch.Stitcher.init(gpa, .{ .pixels = first, .width = w, .height = h }, @min(png.max_side, png.max_pixels / w));
    }
    const auto = p.id() == .scroll and p.flag("auto");
    var wheel_at: i64 = 0;
    var still: u8 = 0;
    var missed = false;
    pace.next = 1;
    while (true) {
        const now = clock.timeline.media(sys.monoNs());
        if (auto and now >= wheel_at and now < duration) {
            if (still >= 4) break;
            if (comptime @hasDecl(@TypeOf(src.*), "scroll")) try src.scroll() else return error.AutoScrollUnsupported;
            wheel_at = now + 250 * std.time.ns_per_ms;
            still += 1;
        }
        const at = @min(duration, pace.nextAt());
        const t = try clock.wait(at);
        if (t >= clock.end) break;
        const due = pace.due(t);
        if (due == 0) continue;
        pace.next += due;
        const pixels = try src.next();
        if (enc) |*e| {
            try e.addFrame(pixels, w, @divFloor(t, std.time.ns_per_ms));
        } else switch (try page.?.push(.{ .pixels = pixels, .width = w, .height = h })) {
            .full => break,
            .no_overlap => missed = true,
            .appended => {
                missed = false;
                still = 0;
            },
            .unchanged => {},
        }
    }
    if (enc) |*e| {
        try e.finish(@divFloor(clock.end, std.time.ns_per_ms));
        return null;
    }
    if (missed) return error.NoScrollOverlap;
    const out = try page.?.result();
    return .{ .width = out.width, .height = out.height, .pixels = @constCast(out.pixels) };
}
