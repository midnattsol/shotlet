//! A drag-to-Applications install has no setup process. Ask on first
//! bundle launch, never on a CLI invocation or in a capture child.
const std = @import("std");
const objc = @import("objc.zig");
const Id = objc.Id;
const get = objc.get;
const one = objc.one;
pub fn string(s: [*:0]const u8) Id {
    return one(Id, objc.class("NSString"), "stringWithUTF8String:", s);
}
fn alert(title: [*:0]const u8, body: [*:0]const u8, first: [*:0]const u8, second: ?[*:0]const u8) bool {
    const panel = get(Id, objc.alloc("NSAlert"), "init") orelse return false;
    defer get(void, panel, "release");
    one(void, panel, "setMessageText:", string(title));
    one(void, panel, "setInformativeText:", string(body));
    _ = one(Id, panel, "addButtonWithTitle:", string(first));
    if (second) |s| _ = one(Id, panel, "addButtonWithTitle:", string(s));
    one(void, get(Id, objc.class("NSApplication"), "sharedApplication"), "activateIgnoringOtherApps:", true);
    return get(isize, panel, "runModal") == 1000;
}
fn defaults() Id {
    return get(Id, objc.class("NSUserDefaults"), "standardUserDefaults");
}
fn read(key: [*:0]const u8) bool {
    return one(bool, defaults(), "boolForKey:", string(key));
}
fn write(key: [*:0]const u8, value: bool) void {
    objc.method(fn (Id, Id, bool, Id) callconv(.c) void)(defaults(), objc.sel("setBool:forKey:"), value, string(key));
}
// Only remove login registration if this setup created it.
fn login(enable: bool) bool {
    if (!enable and !read("ShotletAddedLogin")) return true;
    var lib = std.DynLib.open("/System/Library/Frameworks/ServiceManagement.framework/ServiceManagement") catch return false;
    defer lib.close();
    const cls = objc.class("SMAppService") orelse return false;
    const service = get(Id, cls, "mainAppService") orelse return false;
    if (enable and get(isize, service, "status") == 1) return true;
    var failure: Id = null;
    const method: [*:0]const u8 = if (enable) "registerAndReturnError:" else "unregisterAndReturnError:";
    if (!one(bool, service, method, &failure)) return false;
    write("ShotletAddedLogin", enable);
    return !enable or get(isize, service, "status") == 1;
}
pub fn enabled() bool {
    return read("ShotletPrintScreen");
}
pub fn configure(first: bool) void {
    if (first and one(Id, defaults(), "objectForKey:", string("ShotletPrintScreen")) != null) return;
    const was = enabled();
    const enable = if (was) !alert("Stop using Shotlet for screenshots?", "Release F13 and Command-Shift-4 and remove the login item added by Shotlet.", "Turn off", "Keep using Shotlet") else alert("Use Shotlet for screenshots?", "Capture an area with Command-Shift-4 or Print Screen on keyboards that send F13. Shotlet will start at login. If another shortcut is assigned, you may need to free it in Keyboard Settings.", "Use Shotlet", "Keep current shortcuts");
    write("ShotletPrintScreen", enable);
    if (was != enable and !login(enable)) {
        _ = alert("Check Login Items", "Open System Settings > General > Login Items to manage Shotlet. The shortcut works while Shotlet is running.", "OK", null);
    }
}
pub fn conflict(f13: bool, area: bool) void {
    const title = if (!area and !f13) "Both screenshot shortcuts are busy" else if (!area) "Command-Shift-4 is busy" else "F13 is busy";
    _ = alert(title, "Check System Settings > Keyboard > Keyboard Shortcuts > Screenshots. Disable the conflicting shortcut, then reopen Shotlet. Command-Shift-A also selects an area.", "OK", null);
}
