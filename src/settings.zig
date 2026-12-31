const std = @import("std");
const builtin = @import("builtin");
const rl = @import("raylib");
const draw = @import("draw.zig");
const Ai = @import("ai.zig").Ai;
const Server = @import("ai.zig").Server;

const Io = std.Io;
const Rect = rl.Rectangle;
const visible_rows = 5;

const Stored = struct {
    url: []const u8 = "http://localhost:11434",
    token: []const u8 = "",
    model: []const u8 = "",
};

pub const Settings = struct {
    url: draw.TextField = .{},
    token: draw.TextField = .{},
    model: draw.TextField = .{},
    open: bool = false,
    focus: enum { none, url, token } = .none,
    list_open: bool = false,
    list_scroll: usize = 0,
    save_failed: bool = false,

    pub fn server(settings: *const Settings) Server {
        return .{ .url = settings.url.slice(), .token = settings.token.slice() };
    }

    pub fn load(io: Io, arena: std.mem.Allocator, environ: *const std.process.Environ.Map) Settings {
        const stored = read(io, arena, environ) catch Stored{};
        var settings: Settings = .{};
        settings.url.set(stored.url);
        settings.token.set(stored.token);
        settings.model.set(stored.model);
        return settings;
    }

    fn read(io: Io, arena: std.mem.Allocator, environ: *const std.process.Environ.Map) !Stored {
        const path = try std.fs.path.join(arena, &.{ try directory(arena, environ), file_name });
        const bytes = try Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(64 * 1024));
        return std.json.parseFromSliceLeaky(Stored, arena, bytes, .{ .ignore_unknown_fields = true });
    }

    pub fn save(settings: *Settings, io: Io, gpa: std.mem.Allocator, environ: *const std.process.Environ.Map) void {
        settings.write(io, gpa, environ) catch {
            settings.save_failed = true;
            return;
        };
        settings.save_failed = false;
    }

    fn write(settings: *const Settings, io: Io, gpa: std.mem.Allocator, environ: *const std.process.Environ.Map) !void {
        var arena_state: std.heap.ArenaAllocator = .init(gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const stored: Stored = .{
            .url = settings.url.slice(),
            .token = settings.token.slice(),
            .model = settings.model.slice(),
        };
        const bytes = try std.json.Stringify.valueAlloc(arena, stored, .{ .whitespace = .indent_2 });
        var dir = try Io.Dir.cwd().createDirPathOpen(io, try directory(arena, environ), .{});
        defer dir.close(io);
        try dir.writeFile(io, .{
            .sub_path = file_name,
            .data = bytes,
            .flags = .{ .permissions = if (builtin.os.tag == .windows) .default_file else .fromMode(0o600) },
        });
    }

    pub fn render(settings: *Settings, ai: *Ai) bool {
        rl.drawRectangleRec(.init(-2000, -2000, 6000, 6000), draw.fade(draw.ink, 0.7));
        draw.panel(.init(240, 70, 800, 580), draw.cream);
        draw.title("SETTINGS", 640, 88, 48, draw.yellow, .center);

        const list_was_open = settings.list_open;
        draw.input_enabled = !list_was_open;
        const url_field: Rect = .init(280, 184, 720, 46);
        const token_field: Rect = .init(280, 272, 720, 46);
        draw.text("AI server address", 282, 154, 21, draw.ink, .left);
        settings.url.show(url_field, settings.focus == .url, false, "http://localhost:11434");
        draw.text("API token (leave empty for local Ollama)", 282, 242, 21, draw.ink, .left);
        settings.token.show(token_field, settings.focus == .token, true, "none");
        if (draw.input_enabled and rl.isMouseButtonPressed(.left)) {
            settings.focus = if (rl.checkCollisionPointRec(draw.mouse, url_field)) .url else if (rl.checkCollisionPointRec(draw.mouse, token_field)) .token else .none;
        }
        if (draw.input_enabled and rl.isKeyPressed(.tab)) settings.focus = if (settings.focus == .url) .token else .url;

        if (draw.button(.init(284, 344, 230, 60), "FIND MODELS", draw.blue, .{ .size = 26, .enabled = !ai.searching })) {
            settings.focus = .none;
            ai.findModels(settings.server());
        }
        const status, const status_color = searchStatus(ai);
        _ = draw.wrapped(status, 540, 350, 450, 19, status_color);

        draw.text("System One model", 282, 424, 21, draw.ink, .left);
        const model_field: Rect = .init(284, 456, 712, 50);
        const model_label = if (settings.model.len == 0) "None: AI players use the strategy book" else draw.fmt("{s}", .{settings.model.slice()});
        if (dropdownHead(model_field, model_label, ai.models.count > 0)) {
            settings.list_open = true;
            settings.list_scroll = 0;
            settings.focus = .none;
        }

        if (settings.save_failed) draw.text("Could not save settings to disk.", 640, 522, 18, draw.red, .center);
        const done = draw.button(.init(530, 562, 220, 68), "DONE", draw.green, .{ .size = 32, .key = .escape });
        draw.input_enabled = true;
        if (list_was_open) settings.renderList(ai, model_field);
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
    if (ai.models.count == 0) return .{ "", draw.ink };
    return .{ draw.fmt("Found {d} System One model{s}.", .{ ai.models.count, if (ai.models.count == 1) "" else "s" }), draw.mix(draw.green, draw.ink, 0.35) };
}
