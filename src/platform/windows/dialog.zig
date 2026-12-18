const std = @import("std");
const H = @import("win32.zig").Handle;
const wide = std.unicode.utf8ToUtf16LeStringLiteral;
const FileName = extern struct {
    size: u32 = @sizeOf(FileName),
    owner: ?H = null,
    instance: ?H = null,
    filter: [*:0]const u16 = wide("PNG\x00*.png\x00"),
    custom: ?H = null,
    custom_size: u32 = 0,
    index: u32 = 1,
    file: [*]u16,
    capacity: u32,
    title_buf: ?H = null,
    title_capacity: u32 = 0,
    initial: ?H = null,
    title: ?H = null,
    flags: u32 = 0x80000 | 0x800 | 0x8 | 0x4, // Explorer, path must exist, keep cwd, hide read-only
    offset: u16 = 0,
    extension: u16 = 0,
    default_ext: [*:0]const u16 = wide("png"),
    data: usize = 0,
    hook: ?H = null,
    template: ?H = null,
    reserved: ?H = null,
    dw_reserved: u32 = 0,
    extra_flags: u32 = 0,
};
extern "comdlg32" fn GetSaveFileNameW(*FileName) callconv(.winapi) i32;
extern "comdlg32" fn CommDlgExtendedError() callconv(.winapi) u32;
extern "user32" fn GetActiveWindow() callconv(.winapi) ?H;
pub fn save(gpa: std.mem.Allocator) !?[]u8 {
    var buf: [32768]u16 = @splat(0);
    const suggestion = wide("shotlet.png");
    @memcpy(buf[0..suggestion.len], suggestion);
    var spec: FileName = .{ .owner = GetActiveWindow(), .file = &buf, .capacity = buf.len };
    if (GetSaveFileNameW(&spec) == 0) {
        if (CommDlgExtendedError() != 0) return error.SaveDialogFailed;
        return null;
    }
    return try std.unicode.utf16LeToUtf8Alloc(gpa, std.mem.sliceTo(&buf, 0));
}
