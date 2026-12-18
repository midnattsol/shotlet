//! Send packed frames to ffmpeg and keep the output in the caller's
//! atomic file. Only absolute directories from PATH are searched.
const std = @import("std");
const win = @import("builtin").os.tag == .windows;
const audio = @import("audio.zig");
pub const hasAudio = audio.hasAudio;
const Args = @import("../../encode/ffmpeg_proc.zig").Args;
const Pacer = @import("../../record/timeline.zig").Pacer;
const sys = @import("sys.zig");

fn find(io: std.Io, buf: []u8) ![:0]const u8 {
    var dirs = std.mem.tokenizeScalar(u8, sys.executable_path, if (win) ';' else ':');
    while (dirs.next()) |dir| {
        if (!std.fs.path.isAbsolute(dir)) continue;
        const name = std.fmt.bufPrintSentinel(buf, "{s}" ++ (if (win) "\\ffmpeg.exe" else "/ffmpeg"), .{dir}, 0) catch continue;
        std.Io.Dir.cwd().access(io, name, .{}) catch continue;
        return name;
    }
    return error.NoFfmpeg;
}

pub fn record(io: std.Io, file: std.Io.File, src: anytype, fps: u32, clock: *@import("control.zig").Clock, p: @import("../../cli/parse.zig").Parsed) !void {
    var buf: [4096]u8 = undefined;
    var args: Args = .{};
    var words: [72][]const u8 = undefined;
    var devices = audio.Devices{};
    const inputs = try devices.select(p);
    const argv = try args.streamMp4(try find(io, &buf), src.width, src.height, fps, @import("settings.zig").current.record.quality, inputs, &words);
    var encoder = audio.Encoder{ .argv = argv, .out = file };
    defer encoder.deinit();
    if (inputs.len > 0) {
        try encoder.prepare();
        clock.on_pause = audio.Encoder.pause;
        clock.context = &encoder;
    }
    var pace = Pacer{ .fps = fps };
    var pixels = try src.next();
    clock.start();
    const duration = clock.end;
    const count = pace.due(duration - 1);
    while (pace.next < count) {
        const t = try clock.wait(pace.nextAt());
        if (clock.stopped and pace.next != 0) break;
        const due = @min(count - pace.next, pace.due(t));
        if (due == 0) continue;
        try encoder.open();
        const input = encoder.child.?.stdin orelse return error.NoVideoPipe;
        // Retain the previous picture for missed ticks. Never read a new
        // frame beyond the requested recording interval.
        for (0..due) |i| {
            if (i + 1 == due and pace.next != 0 and t < duration) pixels = try src.next();
            try input.writeStreamingAll(io, std.mem.sliceAsBytes(pixels));
            pace.next += 1;
        }
    }
    if (!clock.stopped) _ = try clock.wait(duration);
    try encoder.finish();
}
