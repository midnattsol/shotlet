//! Test inputs that can be used without a desktop backend.
const std = @import("std");
const testing = std.testing;

/// Fill `px` (rows of `w`) like a screenshot: flat areas, gradients and
/// noise, the same for the same `seed`.
pub fn screenLike(px: []u32, w: u32, seed: u64) void {
    var prng = std.Random.DefaultPrng.init(seed);
    const r = prng.random();
    for (px, 0..) |*p, i| {
        const x: u32 = @intCast(i % w);
        const y: u32 = @intCast(i / w);
        p.* = if ((x / 7 + y / 5) % 3 == 0)
            0xFF000000 | ((x * 8 & 0xFF) << 16) | ((y * 13 & 0xFF) << 8) | @as(u32, @intCast(i % 251))
        else if (r.intRangeAtMost(u8, 0, 9) == 0)
            0xFF000000 | @as(u32, r.int(u24))
        else
            0xFF202428;
    }
}

/// A system file's bytes (owned, up to `max`), or null when it is not
/// there: fuzz seeds and samples the test can do without.
pub fn optionalFile(path: []const u8, max: usize) !?[]u8 {
    return std.Io.Dir.cwd().readFileAlloc(testing.io, path, testing.allocator, .limited(max)) catch |err| switch (err) {
        error.FileNotFound, error.NotDir, error.AccessDenied => null,
        else => return err,
    };
}
