const std = @import("std");
pub var io: std.Io = undefined;
pub fn monoNs() i64 {
    return @intCast(std.Io.Clock.awake.now(io).toNanoseconds());
}
pub fn monoMs() i64 {
    return @divFloor(monoNs(), std.time.ns_per_ms);
}
pub fn realtimeMs() i64 {
    return std.Io.Clock.real.now(io).toMilliseconds();
}
pub fn realtimeSec() i64 {
    return @divFloor(realtimeMs(), 1000);
}
pub fn mapFile(path: []const u8, min: u64, max: u64) ![]const u8 {
    const bytes = try std.Io.Dir.cwd().readFileAlloc(io, path, std.heap.smp_allocator, .limited(@intCast(max)));
    errdefer unmapFile(bytes);
    if (bytes.len < min) return error.BadSize;
    return bytes;
}
pub fn unmapFile(bytes: []const u8) void {
    std.heap.smp_allocator.free(bytes);
}
pub fn futexWait(addr: *const std.atomic.Value(u32), expected: u32, ms: ?u32) void {
    io.futexWaitTimeout(u32, &addr.raw, expected, if (ms) |n| .{ .duration = .{ .clock = .awake, .raw = .fromMilliseconds(n) } } else .none) catch {};
}
pub fn futexWake(addr: *const std.atomic.Value(u32), n: u32) void {
    io.futexWake(u32, &addr.raw, n);
}
pub fn readFileAlloc(gpa: std.mem.Allocator, path: []const u8, max: usize) ![]u8 {
    return std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(max)) catch |err| switch (err) {
        error.FileNotFound => error.NotFound,
        else => err,
    };
}
pub fn getRandom(buf: []u8) void {
    io.random(buf);
}
pub const fd_t = std.Io.File;
pub fn writeAllBlocking(file: fd_t, data: []const u8) !void {
    try file.writeStreamingAll(io, data);
}
pub var executable_path: []const u8 = "";

const cwd = std.Io.Dir.cwd;
const windows = @import("builtin").os.tag == .windows;
pub fn mkdirAll(dir: []const u8, mode: u32) void {
    _ = cwd().createDirPathStatus(io, dir, if (windows) .default_dir else .fromMode(@intCast(mode))) catch return;
}
pub fn mkdirMode(dir: []const u8, mode: u32) void {
    cwd().createDir(io, dir, if (windows) .default_dir else .fromMode(@intCast(mode))) catch return;
}
pub fn removeTree(dir: []const u8) void {
    cwd().deleteTree(io, dir) catch return;
}
pub fn rename(old: []const u8, new: []const u8) !void {
    try cwd().rename(old, cwd(), new, io);
}
pub fn createExclusive(name: []const u8, mode: u32) !fd_t {
    return cwd().createFile(io, name, .{ .exclusive = true, .permissions = if (windows) .default_file else .fromMode(@intCast(mode)) });
}
pub const writeAll = writeAllBlocking;
pub fn close(file: fd_t) void {
    file.close(io);
}
pub fn fileSize(name: []const u8) !u64 {
    return (try cwd().statFile(io, name, .{})).size;
}
pub fn mtimeSec(name: []const u8) ?i64 {
    const stat = cwd().statFile(io, name, .{}) catch return null;
    return @divFloor(stat.mtime.toMilliseconds(), 1000);
}
const DirEntry = struct { name: []u8, is_dir: bool };
pub fn freeNames(gpa: std.mem.Allocator, names: []const DirEntry) void {
    for (names) |entry| gpa.free(entry.name);
}
pub fn listDir(gpa: std.mem.Allocator, name: []const u8) ![]DirEntry {
    var dir = cwd().openDir(io, name, .{ .iterate = true }) catch |err| switch (err) {
        error.FileNotFound => return error.NotFound,
        else => return err,
    };
    defer dir.close(io);
    var iter = dir.iterate();
    var out: std.ArrayList(DirEntry) = .empty;
    errdefer {
        freeNames(gpa, out.items);
        out.deinit(gpa);
    }
    while (try iter.next(io)) |e| {
        try out.ensureUnusedCapacity(gpa, 1);
        out.appendAssumeCapacity(.{ .name = try gpa.dupe(u8, e.name), .is_dir = e.kind == .directory });
    }
    return out.toOwnedSlice(gpa);
}

pub fn writeAtomic(name: []const u8, data: []const u8, mode: u32) !void {
    var out = try cwd().createFileAtomic(io, name, .{ .replace = true, .permissions = if (windows) .default_file else .fromMode(@intCast(mode)) });
    defer out.deinit(io);
    try out.file.writeStreamingAll(io, data);
    try out.replace(io);
}
pub fn lockConfig(dir: []const u8) !fd_t {
    var buf: [4096]u8 = undefined;
    const path = try std.fmt.bufPrint(&buf, "{s}/config.lock", .{dir});
    const f = try cwd().createFile(io, path, .{ .truncate = false, .permissions = if (windows) .default_file else .fromMode(0o600) });
    errdefer f.close(io);
    for (0..200) |_| {
        if (try tryLock(f)) return f;
        try io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.ConfigBusy;
}
pub fn tryLock(f: fd_t) !bool {
    if (windows) return @import("../api/capture.zig").native.tryLock(f);
    return f.tryLock(io, .exclusive);
}
