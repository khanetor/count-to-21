const std = @import("std");
const builtin = @import("builtin");
const rl = @import("raylib");
const draw = @import("draw.zig");
const screen = @import("screen.zig");
const rules = @import("count_to_21").game;
const Table = @import("table.zig").Table;
const animals = @import("table.zig").animals;
const Ai = @import("ai.zig").Ai;
const Settings = @import("settings.zig").Settings;
const Lesson = @import("coach.zig").Lesson;

const Screen = enum { title, setup, table };

const App = struct {
    init: std.process.Init,
    ai: Ai,
    settings: Settings,
    lesson: Lesson = .{},
    screen: Screen = .title,
    controls: [rules.max_seats]rules.Control = .{ .ai, .ai, .human, .ai, .ai },
    table: Table = undefined,
    toggle_screen: bool = false,
    quit: bool = false,

    fn frame(app: *App) void {
        app.updateScreenMode();
        app.updateModels();
        if (app.screen == .table and !app.settings.open) app.table.update(&app.ai, &app.settings);
        rl.beginDrawing();
        defer rl.endDrawing();
        draw.beginFrame();
        defer draw.endFrame();
        draw.background();
        const settings_were_open = app.settings.open;
        const lesson_was_open = app.lesson.open;
        draw.input_enabled = !settings_were_open and !lesson_was_open;
        switch (app.screen) {
            .title => app.renderTitle(),
            .setup => app.renderSetup(),
            .table => app.renderTable(),
        }
        const screen_label = if (screen.isFull()) "WINDOW" else "FULL SCREEN";
        if (draw.button(.init(1146, 640, 118, 34), screen_label, draw.navy, .{ .size = 16 })) app.toggle_screen = true;
        draw.input_enabled = true;
        if (lesson_was_open) app.lesson.render();
        if (settings_were_open and app.settings.render(&app.ai)) {
            app.settings.full_screen = screen.isFull();
            app.settings.close(app.init.io, app.init.gpa, app.init.environ_map);
            app.ai.restart();
            if (app.screen == .table) app.table.askAgain();
        }
    }

    fn updateScreenMode(app: *App) void {
        const leave = rl.isKeyPressed(.escape) and screen.isFull() and !app.settings.open and !app.lesson.open;
        if (!app.toggle_screen and !leave and !rl.isKeyPressed(.f11)) return;
        app.toggle_screen = false;
        app.settings.full_screen = !screen.isFull();
        screen.toggle();
        if (!app.settings.open) app.settings.write(app.init.io, app.init.gpa, app.init.environ_map) catch {};
    }

    fn updateModels(app: *App) void {
        app.ai.update();
        const models = &app.ai.models;
        if (models.count > 0 and !models.contains(app.settings.model.slice())) app.settings.model.set(models.get(0));
    }

    fn renderTable(app: *App) void {
        app.table.render(app.settings.coach);
        if (draw.button(.init(16, 640, 92, 30), "MENU", draw.navy, .{ .size = 16 })) {
            app.ai.restart();
            app.screen = .title;
        }
        if (draw.button(.init(16, 680, 92, 30), "SETTINGS", draw.navy, .{ .size = 16 })) app.settings.open = true;
        const status = if (app.ai.online) draw.fmt("AI players: {s}", .{app.settings.model.slice()}) else "AI players: strategy book";
        draw.text(status, 1266, 694, 15, draw.fade(draw.white, 0.7), .right);
    }

    fn renderTitle(app: *App) void {
        const time: f32 = @floatCast(rl.getTime());
        draw.cardFace(.{ .rank = 1, .suit = .spades, .id = 0 }, .init(560, 196 + 6 * @sin(time * 2)), 1.7, 1);
        draw.cardFace(.{ .rank = 13, .suit = .hearts, .id = 0 }, .init(720, 196 + 6 * @sin(time * 2 + 1)), 1.7, 1);
        bouncingTitle("COUNT TO 21", 300, 110);
        for (animals, 0..) |animal, i| {
            const n: f32 = @floatFromInt(i);
            const spot = [_]f32{ 90, 215, 340, 985, 1130 };
            draw.avatar(animal, .init(spot[i], 560 + 12 * @abs(@sin(time * 3 + n))), 52, .happy);
        }
        if (draw.button(.init(500, 470, 280, 96), "PLAY", draw.yellow, .{ .size = 52, .key = .enter, .pulse = true })) app.screen = .setup;
        if (draw.button(.init(420, 610, 180, 60), "HOW TO COUNT", draw.purple, .{ .size = 22 })) app.lesson.open = true;
        if (draw.button(.init(612, 610, 134, 60), "SETTINGS", draw.navy, .{ .size = 22 })) app.settings.open = true;
        if (draw.button(.init(758, 610, 102, 60), "QUIT", draw.navy, .{ .size = 22 })) app.quit = true;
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
                .human => .ai,
                .ai => .empty,
            };
            if (control.* == .human) humans += 1;
        }
        if (draw.button(.init(330, 560, 200, 80), "BACK", draw.navy, .{ .size = 34 })) app.screen = .title;
        if (draw.button(.init(560, 556, 390, 88), "START", draw.green, .{ .size = 46, .key = .enter, .enabled = humans > 0, .pulse = humans > 0 })) {
            var seed: u64 = undefined;
            app.init.io.random(std.mem.asBytes(&seed));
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
    if (builtin.os.tag != .macos) {
        const icon = try rl.loadImageFromMemory(".png", @embedFile("assets/icon.png"));
        defer icon.unload();
        rl.setWindowIcon(icon);
    }
    try draw.loadFonts();
    defer draw.unloadFonts();

    var app: App = .{
        .init = init,
        .ai = .init(init.io, init.gpa),
        .settings = .load(init.io, init.arena.allocator(), init.environ_map),
    };
    defer app.ai.deinit();
    app.ai.findModels(app.settings.server());
    app.toggle_screen = app.settings.full_screen;
    while (!rl.windowShouldClose() and !app.quit) app.frame();
}

test {
    _ = @import("ai.zig");
}
