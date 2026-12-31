const std = @import("std");
const builtin = @import("builtin");
const rl = @import("raylib");
const draw = @import("draw.zig");
const Ai = @import("ai.zig").Ai;
const Server = @import("ai.zig").Server;
const max_models = @import("ai.zig").max_models;
const sameOrigin = @import("ai.zig").sameOrigin;
const sendsTokenInClear = @import("ai.zig").sendsTokenInClear;

const Mode = @import("coach.zig").Mode;

const Io = std.Io;
const Rect = rl.Rectangle;
const visible_rows = 5;

const Stored = struct {
    url: []const u8 = "http://localhost:11434",
    token: []const u8 = "",
    model: []const u8 = "",
    coach: Mode = .guide,
    full_screen: bool = false,
};

pub const Settings = struct {
    url: draw.TextField = .{},
    token: draw.TextField = .{},
    model: draw.TextField = .{},
    coach: Mode = .guide,
    full_screen: bool = false,
    open: bool = false,
    focus: enum { none, url, token } = .none,
    list_open: bool = false,
    list_scroll: usize = 0,
    checked_url: draw.TextField = .{},
    save_failed: bool = false,
    notice: [:0]const u8 = "",

    pub fn server(settings: *const Settings) Server {
        return .{ .url = settings.url.slice(), .token = settings.token.slice() };
    }

    pub fn load(io: Io, arena: std.mem.Allocator, environ: *const std.process.Environ.Map) Settings {
        var settings: Settings = .{};
        const stored = read(io, arena, environ) catch |failure| blk: {
            if (failure != error.FileNotFound and failure != error.NoHome) {
                keepUnreadable(io, arena, environ) catch {};
                settings.notice = "Old settings were unreadable. Kept as settings.old.json.";
            }
            break :blk Stored{};
        };
        settings.url.set(stored.url);
        settings.checked_url.set(stored.url);
        settings.token.set(stored.token);
        settings.model.set(stored.model);
        settings.coach = stored.coach;
        settings.full_screen = stored.full_screen;
        return settings;
    }

    fn read(io: Io, arena: std.mem.Allocator, environ: *const std.process.Environ.Map) !Stored {
        const path = try std.fs.path.join(arena, &.{ try directory(arena, environ), file_name });
        const bytes = try Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(64 * 1024));
        return std.json.parseFromSliceLeaky(Stored, arena, bytes, .{ .ignore_unknown_fields = true });
    }

    fn keepUnreadable(io: Io, arena: std.mem.Allocator, environ: *const std.process.Environ.Map) !void {
        var dir = try Io.Dir.cwd().openDir(io, try directory(arena, environ), .{});
        defer dir.close(io);
        try dir.rename(file_name, dir, "settings.old.json", io);
    }

    pub fn close(settings: *Settings, io: Io, gpa: std.mem.Allocator, environ: *const std.process.Environ.Map) void {
        const failed_before = settings.save_failed;
        settings.save_failed = false;
        settings.notice = "";
        settings.write(io, gpa, environ) catch {
            settings.save_failed = !failed_before;
            settings.notice = "Could not save to disk. Press DONE again to go on.";
        };
        settings.open = settings.save_failed;
    }

    fn dropCredentialsOfOldServer(settings: *Settings, ai: *Ai) void {
        if (sameOrigin(settings.url.slice(), settings.checked_url.slice())) return;
        settings.checked_url.set(settings.url.slice());
        if (settings.token.len > 0) settings.notice = "New server, so the old token was removed.";
        settings.token.set("");
        settings.model.set("");
        ai.forgetModels();
    }

    pub fn write(settings: *const Settings, io: Io, gpa: std.mem.Allocator, environ: *const std.process.Environ.Map) !void {
        var arena_state: std.heap.ArenaAllocator = .init(gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const stored: Stored = .{
            .url = settings.url.slice(),
            .token = settings.token.slice(),
            .model = settings.model.slice(),
            .coach = settings.coach,
            .full_screen = settings.full_screen,
        };
        const bytes = try std.json.Stringify.valueAlloc(arena, stored, .{ .whitespace = .indent_2 });
        var dir = try Io.Dir.cwd().createDirPathOpen(io, try directory(arena, environ), .{});
        defer dir.close(io);
        var file = try dir.createFileAtomic(io, file_name, .{
            .permissions = if (builtin.os.tag == .windows) .default_file else .fromMode(0o600),
            .replace = true,
        });
        defer file.deinit(io);
        try file.file.writeStreamingAll(io, bytes);
        try file.replace(io);
    }

    pub fn render(settings: *Settings, ai: *Ai) bool {
        rl.drawRectangleRec(.init(-2000, -2000, 6000, 6000), draw.fade(draw.ink, 0.7));
        draw.panel(.init(240, 46, 800, 640), draw.cream);
        draw.title("SETTINGS", 640, 62, 48, draw.yellow, .center);

        const list_was_open = settings.list_open;
        draw.input_enabled = !list_was_open;
        const url_field: Rect = .init(280, 150, 720, 46);
        const token_field: Rect = .init(280, 236, 720, 46);
        draw.text("AI server address", 282, 120, 21, draw.ink, .left);
        settings.url.show(url_field, settings.focus == .url, false, "http://localhost:11434");
        draw.text("API token (leave empty for local Ollama)", 282, 206, 21, draw.ink, .left);
        settings.token.show(token_field, settings.focus == .token, true, "none");
        if (draw.input_enabled and rl.isMouseButtonPressed(.left)) {
            settings.focus = if (rl.checkCollisionPointRec(draw.mouse, url_field)) .url else if (rl.checkCollisionPointRec(draw.mouse, token_field)) .token else .none;
        }
        if (draw.input_enabled and rl.isKeyPressed(.tab)) settings.focus = if (settings.focus == .url) .token else .url;

        if (settings.focus != .url) settings.dropCredentialsOfOldServer(ai);

        if (draw.button(.init(284, 304, 230, 60), "FIND MODELS", draw.blue, .{ .size = 26, .enabled = !ai.searching })) {
            settings.focus = .none;
            settings.dropCredentialsOfOldServer(ai);
            ai.findModels(settings.server());
        }
        const status, const status_color = if (settings.token.len > 0 and sendsTokenInClear(settings.url.slice()))
            .{ "This address is not encrypted: others on the network can read your token. Use https if you can.", draw.red }
        else
            searchStatus(ai);
        _ = draw.wrapped(status, 540, 322, 450, 19, status_color);

        draw.text("System One model", 282, 380, 21, draw.ink, .left);
        const model_field: Rect = .init(284, 410, 712, 50);
        const model_label = if (settings.model.len == 0) "None: AI players use the strategy book" else draw.fmt("{s}", .{settings.model.slice()});
        if (dropdownHead(model_field, model_label, ai.models.count > 0)) {
            settings.list_open = true;
            settings.list_scroll = 0;
            settings.focus = .none;
        }

        draw.text("Coach", 282, 476, 21, draw.ink, .left);
        const modes = [_]struct { mode: Mode, label: [:0]const u8, about: [:0]const u8 }{
            .{ .mode = .guide, .label = "GUIDE", .about = "Shows the count, the best move, and why." },
            .{ .mode = .quiz, .label = "QUIZ", .about = "Hides the count and asks you for it after each round." },
            .{ .mode = .off, .label = "OFF", .about = "Just blackjack." },
        };
        for (modes, 0..) |entry, i| {
            const rect: Rect = .init(284 + @as(f32, @floatFromInt(i)) * 150, 506, 136, 50);
            const chosen = settings.coach == entry.mode;
            if (draw.button(rect, entry.label, if (chosen) draw.orange else draw.gray, .{ .size = 22 })) settings.coach = entry.mode;
            if (chosen) draw.text(entry.about, 284, 566, 18, draw.ink, .left);
        }

        draw.text(settings.notice, 990, 566, 18, draw.red, .right);
        const done = draw.button(.init(530, 604, 220, 66), "DONE", draw.green, .{ .size = 32, .key = .escape });
        draw.input_enabled = true;
        if (list_was_open) settings.renderList(ai, model_field);
        if (done) settings.dropCredentialsOfOldServer(ai);
        return done;
    }

    fn renderList(settings: *Settings, ai: *Ai, head: Rect) void {
        const rows = @min(ai.models.count, visible_rows);
        const row_height = 44;
        const list: Rect = .init(head.x, head.y - @as(f32, @floatFromInt(rows)) * row_height - 8, head.width, @as(f32, @floatFromInt(rows)) * row_height);
        const wheel = rl.getMouseWheelMove();
        if (wheel > 0) settings.list_scroll -|= 1;
        if (wheel < 0) settings.list_scroll = @min(settings.list_scroll + 1, ai.models.count - rows);
        draw.round(draw.grow(list, 4), 16, draw.ink);
        draw.round(list, 12, draw.white);
        for (0..rows) |i| {
            const index = settings.list_scroll + i;
            const name = ai.models.get(index);
            const row: Rect = .init(list.x, list.y + @as(f32, @floatFromInt(i)) * row_height, list.width, row_height);
            const chosen = std.mem.eql(u8, name, settings.model.slice());
            if (rl.checkCollisionPointRec(draw.mouse, row) or chosen) draw.round(draw.grow(row, -3), 9, draw.fade(draw.yellow, if (chosen) 0.75 else 0.4));
            draw.text(draw.fmt("{s}", .{name}), row.x + 16, row.y + 10, 22, draw.ink, .left);
            if (draw.clicked(row)) {
                settings.model.set(name);
                settings.list_open = false;
                return;
            }
        }
        if (ai.models.count > rows) {
            draw.text(draw.fmt("{d}-{d} of {d}, scroll for more", .{ settings.list_scroll + 1, settings.list_scroll + rows, ai.models.count }), head.x + head.width - 62, head.y + 16, 17, draw.gray, .right);
        }
        if (rl.isKeyPressed(.escape) or rl.isMouseButtonReleased(.left)) settings.list_open = false;
    }
};

const file_name = "settings.json";

fn directory(arena: std.mem.Allocator, environ: *const std.process.Environ.Map) ![]const u8 {
    const app = "count-to-21";
    switch (builtin.os.tag) {
        .windows => return std.fs.path.join(arena, &.{ environ.get("APPDATA") orelse return error.NoHome, app }),
        .macos => return std.fs.path.join(arena, &.{ environ.get("HOME") orelse return error.NoHome, "Library", "Application Support", app }),
        else => {
            if (environ.get("XDG_CONFIG_HOME")) |base| return std.fs.path.join(arena, &.{ base, app });
            return std.fs.path.join(arena, &.{ environ.get("HOME") orelse return error.NoHome, ".config", app });
        },
    }
}

fn dropdownHead(rect: Rect, label: [:0]const u8, enabled: bool) bool {
    const hovered = enabled and draw.input_enabled and rl.checkCollisionPointRec(draw.mouse, rect);
    draw.round(draw.grow(rect, 4), 16, draw.ink);
    draw.round(rect, 12, if (hovered) draw.mix(draw.white, draw.yellow, 0.25) else draw.white);
    draw.text(label, rect.x + 16, rect.y + 13, 22, if (enabled) draw.ink else draw.gray, .left);
    if (enabled) draw.arrow(rect.x + rect.width - 32, rect.y + 25);
    return enabled and draw.clicked(rect);
}

fn searchStatus(ai: *const Ai) struct { [:0]const u8, rl.Color } {
    if (ai.searching) return .{ "Looking for System One models...", draw.ink };
    if (ai.search_failure) |failure| return .{ switch (failure) {
        error.Unreachable => "No answer. Check the address, and that the server is running.",
        error.Rejected => "The server rejected the token.",
        error.BadReply => "The server answered, but not with a model list.",
        error.NoModels => "Connected, but this server has no System One models.",
        error.Timeout => "The server took too long to answer.",
    }, draw.red };
    if (ai.models.count == 0) return .{ "Press FIND MODELS to list what this server offers.", draw.ink };
    if (ai.models.count == max_models) return .{ draw.fmt("Showing the first {d} System One models.", .{max_models}), draw.ink };
    return .{ draw.fmt("Found {d} System One model{s}.", .{ ai.models.count, if (ai.models.count == 1) "" else "s" }), draw.mix(draw.green, draw.ink, 0.35) };
}
