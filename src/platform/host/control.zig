//! One live recorder per user. OS file locks are released even if the
//! recorder exits abruptly. A separate byte holds the desired state so
//! Windows mandatory locks never block reads of the command.
const std = @import("std");
const sys = @import("sys.zig");
const env = @import("../../app/env.zig");
const Parsed = @import("../../cli/parse.zig").Parsed;
const Timeline = @import("../../record/timeline.zig").Timeline;
const State = enum(u8) { running, paused, stop, discard };
const File = std.Io.File;
const ioFile = std.Io.Dir.cwd;
fn file(name: []const u8) !File {
    if (env.xdg.state_home == null) return error.NoStateDirectory;
    var buf: env.PathBuf = undefined;
    const path = try env.statePath(&buf, "", name);
    sys.mkdirAll(std.fs.path.dirname(path).?, 0o700);
    return ioFile().createFile(sys.io, path, .{ .read = true, .truncate = false, .permissions = if (@import("builtin").os.tag == .windows) .default_file else .fromMode(0o600) });
}
/// The tray and native shortcuts start independent processes.
pub fn claimEditor() !?File {
    const owner = try file("editor.lock");
    errdefer owner.close(sys.io);
    if (try sys.tryLock(owner)) return owner;
    owner.close(sys.io);
    return null;
}

fn read(f: File) !State {
    var b: [1]u8 = undefined;
    if (try f.readPositionalAll(sys.io, &b, 0) != 1) return error.RecorderStarting;
    return std.enums.fromInt(State, b[0]) orelse error.BadRecordingState;
}
fn write(f: File, state: State) !void {
    try f.writePositionalAll(sys.io, &.{@backingInt(state)}, 0);
}
pub fn request(p: Parsed) !bool {
    var wanted: ?State = null;
    inline for (.{ "pause", "resume", "stop", "discard" }, .{ State.paused, State.running, State.stop, State.discard }) |flag, value| {
        if (p.flag(flag)) wanted = value;
    }
    const status = p.flag("status");
    if (!status and wanted == null) return false;
    if (p.opts.len != 1) return error.ConflictingControls;
    const owner = try file("record.lock");
    defer owner.close(sys.io);
    if (try sys.tryLock(owner)) return error.NotRecording;
    const state = try file("record.state");
    defer state.close(sys.io);
    const current = try read(state);
    if (status) {
        try File.stdout().writeStreamingAll(sys.io, @tagName(current));
        try File.stdout().writeStreamingAll(sys.io, "\n");
    } else {
        if (current == .stop or current == .discard) return error.RecordingEnding;
        try write(state, wanted.?);
    }
    return true;
}
pub const Clock = struct {
    owner: ?File = null,
    state: ?File = null,
    timeline: Timeline = .{},
    end: i64,
    stopped: bool = false,
    on_pause: ?*const fn (*anyopaque) anyerror!void = null,
    context: ?*anyopaque = null,

    pub fn init(duration: i64, controlled: bool) !Clock {
        var self: Clock = .{ .end = duration };
        if (controlled) {
            const owner = try file("record.lock");
            errdefer owner.close(sys.io);
            if (!try sys.tryLock(owner)) return error.AlreadyRecording;
            self.owner = owner;
            const state = try file("record.state");
            errdefer state.close(sys.io);
            try write(state, .running);
            self.state = state;
        }
        return self;
    }
    pub fn deinit(self: *Clock) void {
        if (self.state) |f| f.close(sys.io);
        if (self.owner) |f| f.close(sys.io);
    }
    pub fn start(self: *Clock) void {
        self.timeline.start(sys.monoNs());
    }
    pub fn wait(self: *Clock, at: i64) !i64 {
        while (true) {
            const now = sys.monoNs();
            if (self.state) |f| switch (try read(f)) {
                .discard => return error.Discarded,
                .stop => {
                    self.stopped = true;
                    self.end = @min(self.end, self.timeline.media(now));
                    return self.end;
                },
                .paused => {
                    if (!self.timeline.paused()) {
                        self.timeline.pause(now);
                        if (self.on_pause) |pause| try pause(self.context.?);
                    }
                },
                .running => self.timeline.unpause(now),
            };
            const elapsed = self.timeline.media(now);
            const target = @min(self.end, at);
            if (!self.timeline.paused() and elapsed >= target) return @min(self.end, elapsed);
            const cap = 50 * std.time.ns_per_ms;
            const delay = if (self.timeline.paused()) cap else @min(target - elapsed, cap);
            try sys.io.sleep(.fromNanoseconds(delay), .awake);
        }
    }
};
