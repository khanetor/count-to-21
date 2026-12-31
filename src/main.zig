const std = @import("std");
const rl = @import("raylib");
const draw = @import("draw.zig");
const rules = @import("count_to_21").game;
const Table = @import("table.zig").Table;
const animals = @import("table.zig").animals;

const Screen = enum { title, setup, table };

const App = struct {
    io: std.Io,
    screen: Screen = .title,
    controls: [rules.max_seats]rules.Control = .{ .empty, .human, .human, .human, .empty },
    table: Table = undefined,
    quit: bool = false,

    fn frame(app: *App) void {
        if (app.screen == .table) app.table.update();
        rl.beginDrawing();
        defer rl.endDrawing();
        draw.beginFrame();
        defer draw.endFrame();
        draw.background();
        switch (app.screen) {
            .title => app.renderTitle(),
            .setup => app.renderSetup(),
            .table => {
                app.table.render();
                if (draw.button(.init(20, 642, 92, 52), "QUIT", draw.navy, .{ .size = 20 })) app.screen = .title;
            },
        }
    }

    fn renderTitle(app: *App) void {
        const time: f32 = @floatCast(rl.getTime());
        draw.cardFace(.{ .rank = 1, .suit = .spades, .id = 0 }, .init(560, 196 + 6 * @sin(time * 2)), 1.7, 1);
        draw.cardFace(.{ .rank = 13, .suit = .hearts, .id = 0 }, .init(720, 196 + 6 * @sin(time * 2 + 1)), 1.7, 1);
        bouncingTitle("COUNT TO 21", 300, 110);
        for (animals, 0..) |animal, i| {
            const n: f32 = @floatFromInt(i);
            const spot = [_]f32{ 150, 290, 990, 1130, 1210 };
            draw.avatar(animal, .init(spot[i], 560 + 12 * @abs(@sin(time * 3 + n))), 52, .happy);
        }
        if (draw.button(.init(500, 470, 280, 96), "PLAY", draw.yellow, .{ .size = 52, .key = .enter, .pulse = true })) app.screen = .setup;
        if (draw.button(.init(540, 610, 200, 60), "QUIT", draw.navy, .{ .size = 26 })) app.quit = true;
    }

    fn renderSetup(app: *App) void {
        draw.title("WHO IS PLAYING?", 640, 50, 64, draw.yellow, .center);
        var humans: usize = 0;
        for (&app.controls, animals, 0..) |*control, animal, i| {
            const x = 140 + @as(f32, @floatFromInt(i)) * 200;
            draw.panel(.init(x, 170, 180, 300), if (control.* == .empty) draw.navy else draw.cream);
            draw.avatar(animal, .init(x + 90, 276), 54, if (control.* == .empty) .sad else .happy);
            const label = switch (control.*) {
                .empty => "EMPTY",
                .human => "PLAYER",
                .ai => "AI",
            };
            const color = switch (control.*) {
                .empty => draw.gray,
                .human => draw.blue,
                .ai => draw.purple,
            };
            if (draw.button(.init(x + 18, 384, 144, 62), label, color, .{ .size = 26 })) control.* = switch (control.*) {
                .empty => .human,
                .human, .ai => .empty,
            };
            if (control.* == .human) humans += 1;
        }
        if (draw.button(.init(330, 560, 200, 80), "BACK", draw.navy, .{ .size = 34 })) app.screen = .title;
        if (draw.button(.init(560, 556, 390, 88), "START", draw.green, .{ .size = 46, .key = .enter, .enabled = humans > 0, .pulse = humans > 0 })) {
            var seed: u64 = undefined;
            app.io.random(std.mem.asBytes(&seed));
            app.table = .init(seed, app.controls);
            app.screen = .table;
        }
    }
};

fn bouncingTitle(comptime letters: [:0]const u8, y: f32, size: f32) void {
    const time: f32 = @floatCast(rl.getTime());
    var x = 640 - draw.titleWidth(letters, size) / 2;
    for (letters, 0..) |letter, i| {
        const label = draw.fmt("{c}", .{letter});
        const bounce = @max(@sin(time * 3 - @as(f32, @floatFromInt(i)) * 0.45), 0) * 16;
        draw.title(label, x, y - bounce, size, if (i < 8) draw.white else draw.yellow, .left);
        x += draw.titleWidth(label, size);
    }
}

pub fn main(init: std.process.Init) !void {
    rl.setTraceLogLevel(.warning);
    rl.setConfigFlags(.{ .window_resizable = true, .msaa_4x_hint = true, .vsync_hint = true, .window_highdpi = true });
    rl.initWindow(draw.width, draw.height, "Count to 21");
    defer rl.closeWindow();
    rl.setWindowMinSize(draw.width / 2, draw.height / 2);
    rl.setExitKey(.null);
    try draw.loadFonts();
    defer draw.unloadFonts();

    var app: App = .{ .io = init.io };
    while (!rl.windowShouldClose() and !app.quit) app.frame();
}
