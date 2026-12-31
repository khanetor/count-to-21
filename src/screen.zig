const builtin = @import("builtin");
const rl = @import("raylib");

const native = builtin.os.tag == .macos;
const native_full_screen_style = 1 << 14;
const borderless: rl.ConfigFlags = .{ .borderless_windowed_mode = true };

extern "c" fn sel_registerName(name: [*:0]const u8) *anyopaque;
extern "c" fn objc_msgSend() void;

pub fn isFull() bool {
    if (native) {
        const send: *const fn (*anyopaque, *anyopaque) callconv(.c) usize = @ptrCast(&objc_msgSend);
        return send(rl.getWindowHandle(), sel_registerName("styleMask")) & native_full_screen_style != 0;
    } else {
        return rl.isWindowState(borderless);
    }
}

pub fn toggle() void {
    if (native) {
        const send: *const fn (*anyopaque, *anyopaque, ?*anyopaque) callconv(.c) void = @ptrCast(&objc_msgSend);
        send(rl.getWindowHandle(), sel_registerName("toggleFullScreen:"), null);
    } else {
        rl.toggleBorderlessWindowed();
    }
}
