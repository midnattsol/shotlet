pub const Handle = *anyopaque;

pub const BitmapInfo = extern struct {
    size: u32 = 40,
    width: i32,
    height: i32,
    planes: u16 = 1,
    bits: u16 = 32,
    compression: u32 = 0,
    image_bytes: u32 = 0,
    x_ppm: i32 = 0,
    y_ppm: i32 = 0,
    colors_used: u32 = 0,
    colors_important: u32 = 0,
    palette: u32 = 0,
};

pub extern "user32" fn SetProcessDPIAware() callconv(.winapi) i32;
pub extern "user32" fn GetSystemMetrics(index: i32) callconv(.winapi) i32;
pub extern "user32" fn GetDC(hwnd: ?Handle) callconv(.winapi) ?Handle;
pub extern "user32" fn ReleaseDC(hwnd: ?Handle, dc: Handle) callconv(.winapi) i32;

extern "gdi32" fn GetDeviceCaps(Handle, i32) callconv(.winapi) i32;
pub fn desktopScale() u32 {
    const dc = GetDC(null) orelse return 120;
    defer _ = ReleaseDC(null, dc);
    const dpi = GetDeviceCaps(dc, 88);
    return if (dpi >= 72 and dpi <= 768) @intCast(@divTrunc(dpi * 120 + 48, 96)) else 120;
}

extern "kernel32" fn LockFile(Handle, u32, u32, u32, u32) callconv(.winapi) i32;
extern "kernel32" fn GetLastError() callconv(.winapi) u32;
pub fn tryLock(file: @import("std").Io.File) !bool {
    if (LockFile(file.handle, 0, 0, 1, 0) != 0) return true;
    if (GetLastError() == 33) return false;
    return error.LockFailed;
}
