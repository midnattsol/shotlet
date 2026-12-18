//! FFmpeg opens the chosen devices only while a segment is active. Each
//! pause closes the device and completes the segment. Remux without
//! re-encoding so paused time never enters the output.
const std = @import("std");
const sys = @import("sys.zig");
const env = @import("../../app/env.zig");
const Args = @import("../../encode/ffmpeg_proc.zig").Args;
const Parsed = @import("../../cli/parse.zig").Parsed;
const os = @import("builtin").os.tag;
pub fn hasAudio(p: Parsed) bool {
    return p.flag("mic") or p.flag("mic-device") or p.flag("system-audio") or p.flag("loopback-device");
}
pub const Devices = struct {
    names: [2][512]u8 = undefined,
    inputs: [2]Args.AudioInput = undefined,
    pub fn select(self: *Devices, p: Parsed) ![]const Args.AudioInput {
        var n: usize = 0;
        for ([_]bool{ false, true }) |loop| {
            const name = p.value(if (loop) "loopback-device" else "mic-device");
            if (name == null and !p.flag(if (loop) "system-audio" else "mic")) continue;
            const id = name orelse if (loop) return error.SpecifyLoopbackDevice else if (os == .windows) return error.SpecifyMicrophoneDevice else "default";
            if (id.len == 0) return error.EmptyAudioDevice;
            if (os == .macos and !std.mem.eql(u8, id, "default")) _ = std.fmt.parseInt(u16, id, 10) catch return error.UseAudioDeviceIndex;
            const input = try std.fmt.bufPrintSentinel(&self.names[n], "{s}{s}", .{ switch (os) {
                .windows => "audio=",
                .macos => ":",
                else => "",
            }, id }, 0);
            self.inputs[n] = .{ .driver = switch (os) {
                .windows => "dshow",
                .macos => "avfoundation",
                else => "lavfi",
            }, .device = input.ptr };
            n += 1;
        }
        return self.inputs[0..n];
    }
};

pub const Encoder = struct {
    argv: []const []const u8,
    out: std.Io.File,
    child: ?std.process.Child = null,
    folder: ?[]const u8 = null,
    buf: env.PathBuf = undefined,
    parts: usize = 0,
    pub fn prepare(self: *Encoder) !void {
        if (env.xdg.state_home == null) return error.NoStateDirectory;
        var nonce: [16]u8 = undefined;
        try sys.io.randomSecure(&nonce);
        var dir: env.PathBuf = undefined;
        const parent = try env.stateDir(&dir, "");
        sys.mkdirAll(parent, 0o700);
        const path = try std.fmt.bufPrint(&self.buf, "{s}/video-{x}", .{ parent, &nonce });
        try std.Io.Dir.cwd().createDir(sys.io, path, if (os == .windows) .default_dir else .fromMode(0o700));
        self.folder = path;
    }
    pub fn deinit(self: *Encoder) void {
        if (self.child) |*child| child.kill(sys.io);
        if (self.folder) |dir| sys.removeTree(dir);
    }
    pub fn open(self: *Encoder) !void {
        if (self.child != null) return;
        var buf: env.PathBuf = undefined;
        const file = if (self.folder) |dir| try sys.createExclusive(try std.fmt.bufPrint(&buf, "{s}/{d}.mp4", .{ dir, self.parts }), 0o600) else self.out;
        defer if (self.folder != null) file.close(sys.io);
        self.child = try std.process.spawn(sys.io, .{ .argv = self.argv, .stdin = .pipe, .stdout = .{ .file = file } });
        self.parts += 1;
    }
    pub fn pause(ptr: *anyopaque) !void {
        const self: *Encoder = @ptrCast(@alignCast(ptr));
        const child = if (self.child) |*c| c else return;
        child.stdin.?.close(sys.io);
        child.stdin = null;
        const result = try child.wait(sys.io);
        self.child = null;
        if (!result.success()) return error.FfmpegFailed;
    }
    pub fn finish(self: *Encoder) !void {
        try pause(self);
        const dir = self.folder orelse return;
        var buf: env.PathBuf = undefined;
        const path = try std.fmt.bufPrint(&buf, "{s}/parts.txt", .{dir});
        {
            const list = try sys.createExclusive(path, 0o600);
            defer list.close(sys.io);
            var line: [64]u8 = undefined;
            for (0..self.parts) |i| try sys.writeAll(list, try std.fmt.bufPrint(&line, "file {d}.mp4\n", .{i}));
        }
        var child = try std.process.spawn(sys.io, .{ .argv = &.{ self.argv[0], "-nostdin", "-loglevel", "error", "-f", "concat", "-safe", "1", "-i", path, "-c", "copy", "-movflags", "+frag_keyframe+empty_moov+default_base_moof", "-f", "mp4", "pipe:1" }, .stdout = .{ .file = self.out } });
        defer child.kill(sys.io);
        if (!(try child.wait(sys.io)).success()) return error.AudioMuxFailed;
    }
};
