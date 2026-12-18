//! Own the fullscreen editor for this display. Keep the inode in place:
//! closing the descriptor (including on a crash) releases the lock.
const std = @import("std");
const sys = @import("../../platform/api.zig").sys;
const ipc = @import("../ipc.zig");
const env_mod = @import("../env.zig");

fd: ?sys.fd_t = null,

const Guard = @This();

pub fn enter(env: env_mod.Env) !?Guard {
    return acquire(env.runtime_dir, env.session.tag());
}

fn acquire(dir: []const u8, display: []const u8) !?Guard {
    var buf: env_mod.PathBuf = undefined;
    const path = try ipc.sessionPath(&buf, dir, display, "editor", ".lock");
    const fd = try sys.openAppend(path);
    errdefer sys.close(fd);
    if (try sys.tryLock(fd)) return .{ .fd = fd };
    sys.close(fd);
    return null;
}

pub fn release(self: *Guard) void {
    if (self.fd) |fd| sys.close(fd);
    self.fd = null;
}

test "only one editor per display and immediate reentry after closing" {
    var tmp = try @import("../../testutil.zig").TmpDir.init("shotlet-editor");
    defer tmp.deinit();
    var first = (try acquire(tmp.path, "wl0")).?;
    defer first.release();
    try std.testing.expect(try acquire(tmp.path, "wl0") == null);
    var other = (try acquire(tmp.path, "wl1")).?;
    defer other.release();
    first.release();
    var again = (try acquire(tmp.path, "wl0")).?;
    defer again.release();
}
