//! Native tests that need neither a desktop backend nor platform stubs.
//! Run with zig test src/portable_tests.zig on Linux, macOS or Windows.
comptime {
    _ = @import("geom.zig");
    _ = @import("ui/scale.zig");
    _ = @import("app/accel.zig");
    _ = @import("record/timeline.zig");
    _ = @import("uri.zig");
}
