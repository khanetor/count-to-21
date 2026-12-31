const std = @import("std");
const rl = @import("raylib");
const Card = @import("count_to_21").game.Card;
const Suit = @import("count_to_21").game.Suit;

pub const width = 1280;
pub const height = 720;

pub const ink: rl.Color = .init(27, 22, 56, 255);
pub const cream: rl.Color = .init(255, 249, 232, 255);
pub const yellow: rl.Color = .init(255, 204, 41, 255);
pub const orange: rl.Color = .init(255, 142, 43, 255);
pub const red: rl.Color = .init(242, 70, 84, 255);
pub const green: rl.Color = .init(86, 201, 74, 255);
pub const blue: rl.Color = .init(50, 151, 250, 255);
pub const purple: rl.Color = .init(151, 92, 240, 255);
pub const gray: rl.Color = .init(142, 146, 170, 255);
pub const navy: rl.Color = .init(43, 47, 104, 255);
pub const white: rl.Color = .white;

const V = rl.Vector2;
const Rect = rl.Rectangle;

var display_font: rl.Font = undefined;
var body_font: rl.Font = undefined;
var press_origin: V = .init(-1, -1);
pub var mouse: V = .init(-1, -1);
pub var input_enabled = true;

pub fn loadFonts() !void {
    display_font = try loadFont(@embedFile("assets/LilitaOne-Regular.ttf"));
    body_font = try loadFont(@embedFile("assets/Nunito-ExtraBold.ttf"));
}

fn loadFont(bytes: []const u8) !rl.Font {
    var font = try rl.loadFontFromMemory(".ttf", bytes, 96, null);
    rl.genTextureMipmaps(&font.texture);
    rl.setTextureFilter(font.texture, .trilinear);
    return font;
}

pub fn unloadFonts() void {
    display_font.unload();
    body_font.unload();
}

pub fn beginFrame() void {
    const w: f32 = @floatFromInt(rl.getScreenWidth());
    const h: f32 = @floatFromInt(rl.getScreenHeight());
    const scale = @min(w / width, h / height);
    const offset: V = .init((w - width * scale) / 2, (h - height * scale) / 2);
    mouse = rl.getMousePosition().subtract(offset).scale(1 / scale);
    if (rl.isMouseButtonPressed(.left)) press_origin = mouse;
    rl.gl.rlPushMatrix();
    rl.gl.rlTranslatef(offset.x, offset.y, 0);
    rl.gl.rlScalef(scale, scale, 1);
}

pub fn endFrame() void {
    rl.gl.rlPopMatrix();
}

pub fn fmt(comptime format: []const u8, args: anytype) [:0]const u8 {
    const ring = struct {
        var buffers: [16][520]u8 = undefined;
        var next: usize = 0;
    };
    ring.next = (ring.next + 1) % ring.buffers.len;
    return std.fmt.bufPrintSentinel(&ring.buffers[ring.next], format, args, 0) catch "...";
}

pub const Align = enum { left, center, right };

fn alignedX(font: rl.Font, str: [:0]const u8, x: f32, size: f32, alignment: Align) f32 {
    const w = rl.measureTextEx(font, str, size, 0).x;
    return switch (alignment) {
        .left => x,
        .center => x - w / 2,
        .right => x - w,
    };
}

pub fn text(str: [:0]const u8, x: f32, y: f32, size: f32, color: rl.Color, alignment: Align) void {
    rl.drawTextEx(body_font, str, .init(alignedX(body_font, str, x, size, alignment), y), size, 0, color);
}

pub fn plainTitle(str: [:0]const u8, x: f32, y: f32, size: f32, color: rl.Color, alignment: Align) void {
    rl.drawTextEx(display_font, str, .init(alignedX(display_font, str, x, size, alignment), y), size, 0, color);
}

pub fn title(str: [:0]const u8, x: f32, y: f32, size: f32, color: rl.Color, alignment: Align) void {
    const left = alignedX(display_font, str, x, size, alignment);
    const thick = @max(size * 0.07, 1.5);
    var shadow = ink;
    shadow.a = color.a;
    for (0..12) |i| {
        const angle = @as(f32, @floatFromInt(i)) * std.math.tau / 12;
        const drop: f32 = if (i % 2 == 0) thick * 0.8 else 0;
        rl.drawTextEx(display_font, str, .init(left + @cos(angle) * thick, y + @sin(angle) * thick + drop), size, 0, shadow);
    }
    rl.drawTextEx(display_font, str, .init(left, y), size, 0, color);
}

pub fn titleWidth(str: [:0]const u8, size: f32) f32 {
    return rl.measureTextEx(display_font, str, size, 0).x;
}

pub fn textWidth(str: [:0]const u8, size: f32) f32 {
    return rl.measureTextEx(body_font, str, size, 0).x;
}

pub fn wrapped(str: []const u8, x: f32, top: f32, max_width: f32, size: f32, color: rl.Color) f32 {
    var y = top;
    var paragraphs = std.mem.splitScalar(u8, str, '\n');
    while (paragraphs.next()) |paragraph| {
        var line: []const u8 = paragraph[0..0];
        var words = std.mem.tokenizeScalar(u8, paragraph, ' ');
        while (words.next()) |word| {
            const start = if (line.len == 0) word.ptr else line.ptr;
            const candidate = start[0 .. @intFromPtr(word.ptr) + word.len - @intFromPtr(start)];
            if (line.len > 0 and textWidth(fmt("{s}", .{candidate}), size) > max_width) {
                text(fmt("{s}", .{line}), x, y, size, color, .left);
                y += size * 1.22;
                line = word;
            } else {
                line = candidate;
            }
        }
        text(fmt("{s}", .{line}), x, y, size, color, .left);
        y += size * 1.22;
    }
    return y;
}

pub fn mix(a: rl.Color, b: rl.Color, amount: f32) rl.Color {
    return rl.colorLerp(a, b, amount);
}

pub fn fade(color: rl.Color, alpha: f32) rl.Color {
    return color.fade(alpha);
}

pub fn grow(rect: Rect, by: f32) Rect {
    return .init(rect.x - by, rect.y - by, rect.width + by * 2, rect.height + by * 2);
}

pub fn round(rect: Rect, radius: f32, color: rl.Color) void {
    rl.drawRectangleRounded(rect, @min(radius * 2 / @min(rect.width, rect.height), 1), 10, color);
}

pub fn panel(rect: Rect, color: rl.Color) void {
    var shadow = rect;
    shadow.y += 6;
    round(grow(shadow, 4), 22, fade(ink, 0.35));
    round(grow(rect, 4), 22, ink);
    round(rect, 18, color);
}

pub const ButtonOptions = struct {
    size: f32 = 26,
    enabled: bool = true,
    pulse: bool = false,
    key: rl.KeyboardKey = .null,
    hint: [:0]const u8 = "",
};

fn inside(point: V, rect: Rect) bool {
    return rl.checkCollisionPointRec(point, rect);
}

pub fn clicked(rect: Rect) bool {
    return input_enabled and rl.isMouseButtonReleased(.left) and
        inside(mouse, rect) and inside(press_origin, rect);
}

pub fn button(area: Rect, label: [:0]const u8, base: rl.Color, options: ButtonOptions) bool {
    const active = input_enabled and options.enabled;
    const hovered = active and inside(mouse, area);
    const held = hovered and rl.isMouseButtonDown(.left) and inside(press_origin, area);
    var rect = area;
    if (options.pulse) rect = grow(rect, 3 + 3 * @sin(@as(f32, @floatCast(rl.getTime())) * 7));
    const color = if (!options.enabled) mix(gray, navy, 0.35) else if (hovered) mix(base, white, 0.18) else base;
    const lip: f32 = 7;
    const sink: f32 = if (held) lip - 2 else 0;

    if (options.pulse) round(grow(rect, 8), 26, fade(yellow, 0.85));
    round(grow(rect, 4), 20, ink);
    round(rect, 16, mix(color, ink, 0.38));
    const top: Rect = .init(rect.x, rect.y + sink, rect.width, rect.height - lip);
    round(top, 16, color);
    round(.init(top.x + 5, top.y + 4, top.width - 10, top.height * 0.42), 12, fade(white, if (options.enabled) 0.22 else 0.08));
    const label_color = if (options.enabled) white else fade(white, 0.55);
    title(label, top.x + top.width / 2, top.y + (top.height - options.size) / 2, options.size, label_color, .center);
    if (options.hint.len > 0 and options.enabled) text(options.hint, rect.x + rect.width - 9, rect.y + 3 + sink, 14, fade(white, 0.85), .right);

    return active and (clicked(area) or (options.key != .null and rl.isKeyPressed(options.key)));
}

fn triangle(a: V, b: V, c: V, color: rl.Color) void {
    const cross = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
    if (cross > 0) rl.drawTriangle(a, c, b, color) else rl.drawTriangle(a, b, c, color);
}

pub fn suitColor(suit: Suit) rl.Color {
    return switch (suit) {
        .hearts, .diamonds => red,
        .spades, .clubs => ink,
    };
}

pub fn suitShape(suit: Suit, x: f32, y: f32, s: f32, color: rl.Color) void {
    switch (suit) {
        .hearts => {
            rl.drawCircleV(.init(x - s * 0.23, y - s * 0.16), s * 0.27, color);
            rl.drawCircleV(.init(x + s * 0.23, y - s * 0.16), s * 0.27, color);
            triangle(.init(x - s * 0.47, y - s * 0.03), .init(x + s * 0.47, y - s * 0.03), .init(x, y + s * 0.5), color);
        },
        .diamonds => {
            triangle(.init(x, y - s * 0.52), .init(x - s * 0.4, y), .init(x + s * 0.4, y), color);
            triangle(.init(x, y + s * 0.52), .init(x - s * 0.4, y), .init(x + s * 0.4, y), color);
        },
        .spades => {
            rl.drawCircleV(.init(x - s * 0.22, y + s * 0.1), s * 0.25, color);
            rl.drawCircleV(.init(x + s * 0.22, y + s * 0.1), s * 0.25, color);
            triangle(.init(x - s * 0.45, y), .init(x + s * 0.45, y), .init(x, y - s * 0.52), color);
            triangle(.init(x, y), .init(x - s * 0.18, y + s * 0.5), .init(x + s * 0.18, y + s * 0.5), color);
        },
        .clubs => {
            rl.drawCircleV(.init(x, y - s * 0.24), s * 0.24, color);
            rl.drawCircleV(.init(x - s * 0.24, y + s * 0.1), s * 0.24, color);
            rl.drawCircleV(.init(x + s * 0.24, y + s * 0.1), s * 0.24, color);
            triangle(.init(x, y - s * 0.1), .init(x - s * 0.18, y + s * 0.5), .init(x + s * 0.18, y + s * 0.5), color);
        },
    }
}

pub fn rankLabel(rank: u8) [:0]const u8 {
    const labels = [_][:0]const u8{ "A", "2", "3", "4", "5", "6", "7", "8", "9", "10", "J", "Q", "K" };
    return labels[rank - 1];
}

pub const card_w = 64;
pub const card_h = 90;

pub fn cardFace(card: Card, center: V, scale: f32, flip: f32) void {
    rl.gl.rlPushMatrix();
    defer rl.gl.rlPopMatrix();
    rl.gl.rlTranslatef(center.x, center.y, 0);
    rl.gl.rlScalef(scale * @max(@abs(@cos(flip * std.math.pi)), 0.04), scale, 1);

    const rect: Rect = .init(-card_w / 2, -card_h / 2, card_w, card_h);
    round(.init(rect.x - 3, rect.y + 2, rect.width + 6, rect.height + 6), 12, fade(ink, 0.35));
    round(grow(rect, 3), 12, ink);
    if (flip < 0.5) {
        round(rect, 9, red);
        round(grow(rect, -6), 7, mix(red, white, 0.25));
        round(grow(rect, -9), 5, mix(red, ink, 0.15));
        suitShape(.diamonds, 0, 0, 36, yellow);
        return;
    }
    round(rect, 9, cream);
    const color = suitColor(card.suit);
    plainTitle(rankLabel(card.rank), rect.x + 14, rect.y + 5, 26, color, .center);
    suitShape(card.suit, rect.x + 14, rect.y + 40, 17, color);
    suitShape(card.suit, rect.x + 43, rect.y + 58, 34, color);
}

pub fn chip(center: V, radius: f32, color: rl.Color, label: [:0]const u8) void {
    rl.drawCircleV(.init(center.x, center.y + radius * 0.14), radius + 3, ink);
    rl.drawCircleV(center, radius + 3, ink);
    rl.drawCircleV(center, radius, color);
    for (0..6) |i| {
        const start = @as(f32, @floatFromInt(i)) * 60 - 12;
        rl.drawRing(center, radius * 0.76, radius, start, start + 24, 6, white);
    }
    rl.drawCircleV(center, radius * 0.66, mix(color, white, 0.2));
    if (label.len > 0) title(label, center.x, center.y - radius * 0.36, radius * 0.72, white, .center);
}

const max_visible = 200;

pub const TextField = struct {
    buffer: [4096]u8 = undefined,
    len: usize = 0,
    cursor: usize = 0,

    pub fn set(field: *TextField, value: []const u8) void {
        field.len = @min(value.len, field.buffer.len);
        @memcpy(field.buffer[0..field.len], value[0..field.len]);
        field.cursor = field.len;
    }

    pub fn slice(field: *const TextField) []const u8 {
        return field.buffer[0..field.len];
    }

    fn insert(field: *TextField, char: u8) void {
        if (field.len == field.buffer.len or char <= ' ' or char > '~') return;
        @memmove(field.buffer[field.cursor + 1 .. field.len + 1], field.buffer[field.cursor..field.len]);
        field.buffer[field.cursor] = char;
        field.cursor += 1;
        field.len += 1;
    }

    fn remove(field: *TextField, index: usize) void {
        @memmove(field.buffer[index .. field.len - 1], field.buffer[index + 1 .. field.len]);
        field.len -= 1;
        field.cursor = index;
    }

    fn edit(field: *TextField) void {
        const command = rl.isKeyDown(.left_control) or rl.isKeyDown(.right_control) or
            rl.isKeyDown(.left_super) or rl.isKeyDown(.right_super);
        if (command and rl.isKeyPressed(.v)) {
            if (@as(?[*:0]const u8, rl.cdef.GetClipboardText())) |text_pointer| {
                const pasted = std.mem.span(text_pointer);
                if (pasted.len <= field.buffer.len - field.len) for (pasted) |char| field.insert(char);
            }
        }
        while (true) {
            const char = rl.getCharPressed();
            if (char == 0) break;
            if (!command) field.insert(std.math.cast(u8, char) orelse continue);
        }
        if (typed(.backspace) and field.cursor > 0) {
            if (command) field.set("") else field.remove(field.cursor - 1);
        }
        if (typed(.delete) and field.cursor < field.len) field.remove(field.cursor);
        if (typed(.left)) field.cursor -|= 1;
        if (typed(.right)) field.cursor = @min(field.cursor + 1, field.len);
        if (typed(.home)) field.cursor = 0;
        if (typed(.end)) field.cursor = field.len;
    }

    fn typed(key: rl.KeyboardKey) bool {
        return rl.isKeyPressed(key) or rl.isKeyPressedRepeat(key);
    }

    pub fn show(field: *TextField, rect: Rect, focused: bool, secret: bool, placeholder: [:0]const u8) void {
        if (focused and input_enabled) field.edit();
        round(grow(rect, 4), 16, if (focused) yellow else ink);
        round(rect, 12, white);
        const size = 22;
        const y = rect.y + (rect.height - size) / 2;
        if (field.len == 0 and !focused) {
            text(placeholder, rect.x + 14, y, size, fade(gray, 0.8), .left);
            return;
        }
        const first_visible = field.cursor -| max_visible;
        const last_visible = @min(first_visible + 2 * max_visible, field.len);
        var masked: [2 * max_visible]u8 = @splat('*');
        const shown = if (secret) masked[0 .. last_visible - first_visible] else field.buffer[first_visible..last_visible];
        const cursor = field.cursor - first_visible;
        const room = rect.width - 28;
        var first: usize = 0;
        while (textWidth(fmt("{s}", .{shown[first..cursor]}), size) > room) first += 1;
        var last = shown.len;
        while (last > cursor and textWidth(fmt("{s}", .{shown[first..last]}), size) > room) last -= 1;
        text(fmt("{s}", .{shown[first..last]}), rect.x + 14, y, size, ink, .left);
        if (focused and @mod(rl.getTime(), 1) < 0.6) {
            const caret = rect.x + 15 + textWidth(fmt("{s}", .{shown[first..cursor]}), size);
            rl.drawRectangleRec(.init(caret, y - 1, 2.5, size + 2), ink);
        }
    }
};

pub const Animal = enum { fox, frog, panda, cat, bear, penguin, owl };
pub const Mood = enum { calm, happy, sad };

pub fn avatar(animal: Animal, center: V, radius: f32, mood: Mood) void {
    rl.gl.rlPushMatrix();
    defer rl.gl.rlPopMatrix();
    rl.gl.rlTranslatef(center.x, center.y, 0);
    rl.gl.rlScalef(radius / 50, radius / 50, 1);

    const skin: rl.Color = switch (animal) {
        .fox => orange,
        .frog => .init(112, 210, 84, 255),
        .panda => cream,
        .cat => .init(255, 190, 92, 255),
        .bear => .init(178, 112, 66, 255),
        .penguin => .init(62, 78, 140, 255),
        .owl => .init(150, 104, 205, 255),
    };
    const ear: rl.Color = if (animal == .panda) ink else skin;
    for ([_]f32{ -1, 1 }) |side| switch (animal) {
        .bear, .panda => {
            rl.drawCircleV(.init(side * 36, -36), 21, ink);
            rl.drawCircleV(.init(side * 36, -36), 16, ear);
            rl.drawCircleV(.init(side * 36, -36), 8, mix(ear, white, 0.3));
        },
        .frog => rl.drawCircleV(.init(side * 24, -38), 23, ink),
        .fox, .cat, .owl => {
            triangle(.init(side * 54, -8), .init(side * 45, -72), .init(side * 2, -44), ink);
            triangle(.init(side * 47, -14), .init(side * 41, -62), .init(side * 8, -42), ear);
            triangle(.init(side * 41, -26), .init(side * 38, -51), .init(side * 20, -42), mix(ear, white, 0.45));
        },
        .penguin => {},
    };
    rl.drawCircleV(.init(0, 0), 55, ink);
    rl.drawCircleV(.init(0, 0), 50, skin);
    rl.drawEllipse(0, -32, 26, 9, fade(white, 0.22));

    var eye_y: f32 = -4;
    for ([_]f32{ -1, 1 }) |side| switch (animal) {
        .fox => rl.drawEllipse(@intFromFloat(side * 21), 21, 24, 20, cream),
        .panda => rl.drawEllipse(@intFromFloat(side * 21), -3, 15, 17, ink),
        .penguin => rl.drawCircleV(.init(side * 18, 4), 26, cream),
        .owl => rl.drawCircleV(.init(side * 21, -4), 21, cream),
        .frog => {
            rl.drawCircleV(.init(side * 24, -38), 18, skin);
            rl.drawCircleV(.init(side * 24, -38), 14, white);
        },
        .cat => for ([_]f32{ 10, 20 }) |y| rl.drawLineEx(.init(side * 28, y), .init(side * 46, y - 3), 3, ink),
        .bear => {},
    };
    switch (animal) {
        .bear => rl.drawEllipse(0, 19, 25, 19, mix(skin, cream, 0.6)),
        .penguin => rl.drawEllipse(0, 24, 30, 20, cream),
        .frog => eye_y = -38,
        .cat => for ([_]f32{ -10, 0, 10 }) |x| rl.drawLineEx(.init(x, -47), .init(x, -34), 4, mix(orange, ink, 0.25)),
        else => {},
    }

    const eye_color = if (animal == .panda) white else ink;
    const blink = @mod(rl.getTime() + @as(f64, @floatFromInt(@backingInt(animal))) * 0.83, 3.7) < 0.13;
    for ([_]f32{ -1, 1 }) |side| {
        const x = side * @as(f32, if (animal == .frog) 24 else 20);
        if (mood == .happy) {
            rl.drawRing(.init(x, eye_y + 4), 6, 10.5, 190, 350, 14, eye_color);
        } else if (blink) {
            rl.drawLineEx(.init(x - 8, eye_y), .init(x + 8, eye_y), 4, eye_color);
        } else {
            rl.drawCircleV(.init(x, eye_y), 8.5, eye_color);
            rl.drawCircleV(.init(x - 2.5, eye_y - 3), 3.2, if (animal == .panda) ink else white);
        }
        if (mood == .sad) rl.drawLineEx(.init(x - side * 9, eye_y - 17), .init(x + side * 9, eye_y - 11), 4, if (animal == .panda) white else ink);
    }

    switch (animal) {
        .penguin, .owl => {
            triangle(.init(-11, 9), .init(11, 9), .init(0, 26), ink);
            triangle(.init(-7, 11), .init(7, 11), .init(0, 21), orange);
        },
        .frog => {},
        else => rl.drawEllipse(0, 12, 7, 5, ink),
    }
    switch (animal) {
        .penguin => {
            for ([_]f32{ -1, 1 }) |side| {
                triangle(.init(0, 50), .init(side * 27, 35), .init(side * 27, 65), ink);
                triangle(.init(side * 3, 50), .init(side * 23, 41), .init(side * 23, 59), red);
            }
            rl.drawCircleV(.init(0, 50), 8, ink);
            rl.drawCircleV(.init(0, 50), 5, yellow);
        },
        .owl => {
            triangle(.init(-52, -52), .init(52, -52), .init(0, -78), ink);
            triangle(.init(-52, -52), .init(52, -52), .init(0, -30), ink);
            triangle(.init(-41, -53), .init(41, -53), .init(0, -72), navy);
            triangle(.init(-41, -53), .init(41, -53), .init(0, -35), navy);
            rl.drawLineEx(.init(0, -54), .init(42, -42), 3, yellow);
            rl.drawLineEx(.init(42, -42), .init(42, -26), 5, yellow);
        },
        else => {
            const y: f32 = if (animal == .frog) 6 else 19;
            const half: f32 = if (animal == .frog) 20 else 9;
            if (mood == .happy) {
                rl.drawCircleSector(.init(0, y), half + 3, 0, 180, 16, ink);
                rl.drawCircleSector(.init(0, y + 3), half - 2, 0, 180, 16, red);
            } else if (mood == .sad) {
                rl.drawRing(.init(0, y + half), half - 2, half + 2, 205, 335, 14, ink);
            } else {
                rl.drawRing(.init(0, y - 2), half - 2, half + 2, 25, 155, 14, ink);
            }
        },
    }
}

pub fn background() void {
    const time: f32 = @floatCast(rl.getTime());
    rl.drawRectangleGradientV(-2000, -400, 5280, 1520, .init(66, 178, 255, 255), .init(36, 72, 196, 255));
    for (0..12) |i| {
        const start = @as(f32, @floatFromInt(i)) * 30 + time * 4;
        rl.drawCircleSector(.init(width / 2, height / 2), 2400, start, start + 15, 4, fade(white, 0.07));
    }
}

fn smoothEllipse(y: f32, radius_x: f32, radius_y: f32, color: rl.Color) void {
    rl.gl.rlPushMatrix();
    defer rl.gl.rlPopMatrix();
    rl.gl.rlTranslatef(width / 2, y, 0);
    rl.gl.rlScalef(1, radius_y / radius_x, 1);
    rl.drawCircleSector(.init(0, 0), radius_x, 0, 360, 180, color);
}

pub fn felt() void {
    smoothEllipse(92, 850, 596, ink);
    smoothEllipse(86, 844, 592, .init(228, 138, 54, 255));
    smoothEllipse(80, 830, 574, .init(255, 183, 84, 255));
    smoothEllipse(76, 812, 556, ink);
    smoothEllipse(72, 808, 552, .init(32, 150, 104, 255));
    smoothEllipse(40, 730, 500, .init(42, 174, 116, 255));
}

pub fn arrow(x: f32, y: f32) void {
    triangle(.init(x - 19, y - 13), .init(x + 19, y - 13), .init(x, y + 17), ink);
    triangle(.init(x - 11, y - 9), .init(x + 11, y - 9), .init(x, y + 9), yellow);
}

const Confetto = struct { position: V, velocity: V, color: rl.Color, spin: f32, life: f32 };
var confetti: [160]Confetto = undefined;
var confetti_count: usize = 0;

pub fn burst(center: V) void {
    const colors = [_]rl.Color{ yellow, red, green, blue, purple, orange };
    confetti_count = confetti.len;
    for (&confetti, 0..) |*bit, i| {
        const angle = @as(f32, @floatFromInt(rl.getRandomValue(200, 340))) * std.math.rad_per_deg;
        const speed: f32 = @floatFromInt(rl.getRandomValue(250, 900));
        bit.* = .{
            .position = center,
            .velocity = .init(@cos(angle) * speed, @sin(angle) * speed),
            .color = colors[i % colors.len],
            .spin = @floatFromInt(rl.getRandomValue(0, 360)),
            .life = @as(f32, @floatFromInt(rl.getRandomValue(90, 200))) / 100,
        };
    }
}

pub fn drawConfetti() void {
    const dt = rl.getFrameTime();
    for (confetti[0..confetti_count]) |*bit| {
        if (bit.life <= 0) continue;
        bit.life -= dt;
        bit.velocity.y += 1100 * dt;
        bit.position = bit.position.add(bit.velocity.scale(dt));
        bit.spin += 400 * dt;
        rl.drawRectanglePro(.init(bit.position.x, bit.position.y, 12, 7), .init(6, 3.5), bit.spin, fade(bit.color, @min(bit.life * 2, 1)));
    }
}
