const std = @import("std");
const rl = @import("raylib");
const draw = @import("draw.zig");
const rules = @import("count_to_21").game;
const strategy = @import("count_to_21").strategy;

const Game = rules.Game;
const Rect = rl.Rectangle;
const fmt = draw.fmt;

pub const Mode = enum { guide, quiz, off };

const speech: Rect = .init(18, 18, 412, 178);

pub fn say(headline: [:0]const u8, reason: []const u8, mood: draw.Mood) void {
    draw.panel(speech, draw.cream);
    draw.avatar(.owl, .init(speech.x + 56, speech.y + 92), 38, mood);
    draw.title(headline, speech.x + 114, speech.y + 12, 30, draw.yellow, .left);
    _ = draw.wrapped(reason, speech.x + 114, speech.y + 52, speech.width - 128, 17, draw.ink);
}

pub fn signed(value: i32) [:0]const u8 {
    return if (value > 0) fmt("+{d}", .{value}) else fmt("{d}", .{value});
}

fn countColor(value: i32) rl.Color {
    return if (value > 0) draw.green else if (value < 0) draw.red else draw.gray;
}

pub fn badge(card: rules.Card, x: f32, y: f32, scale: f32) void {
    const value = card.hiLo();
    const radius = 13 * scale;
    rl.drawCircleV(.init(x, y), radius + 2.5, draw.ink);
    rl.drawCircleV(.init(x, y), radius, countColor(value));
    draw.plainTitle(signed(value), x, y - 9 * scale, 17 * scale, draw.white, .center);
}

pub fn countPanel(game: *const Game, hidden: bool) void {
    const rect: Rect = .init(972, 18, 290, 178);
    draw.panel(rect, draw.navy);
    const y = rect.y + 14;
    const running = game.running_count;
    const true_count = game.trueCount();
    draw.title(if (hidden) "?" else signed(running), rect.x + 50, y + 3, 40, if (hidden) draw.yellow else countColor(running), .center);
    draw.title(fmt("{d:.1}", .{game.decksLeft()}), rect.x + 146, y + 5, 36, draw.white, .center);
    draw.title(if (hidden) "?" else signed(true_count), rect.x + 240, y + 3, 40, if (hidden) draw.yellow else countColor(true_count), .center);
    divide(rect.x + 100, y + 27);
    for ([_]f32{ -5, 5 }) |shift| rl.drawLineEx(.init(rect.x + 186, y + 27 + shift), .init(rect.x + 202, y + 27 + shift), 4, draw.white);
    const labels = [_]struct { x: f32, top: [:0]const u8, bottom: [:0]const u8 }{
        .{ .x = 50, .top = "running", .bottom = "count" },
        .{ .x = 146, .top = "decks", .bottom = "left" },
        .{ .x = 240, .top = "true", .bottom = "count" },
    };
    for (labels) |label| {
        draw.text(label.top, rect.x + label.x, y + 52, 16, draw.fade(draw.white, 0.85), .center);
        draw.text(label.bottom, rect.x + label.x, y + 68, 16, draw.fade(draw.white, 0.85), .center);
    }
    const legend = [_]struct { cards: [:0]const u8, value: i32 }{
        .{ .cards = "2-6", .value = 1 },
        .{ .cards = "7-9", .value = 0 },
        .{ .cards = "10-A", .value = -1 },
    };
    for (legend, 0..) |entry, i| {
        const box: Rect = .init(rect.x + 12 + @as(f32, @floatFromInt(i)) * 90, rect.y + 114, 86, 50);
        draw.round(box, 12, draw.cream);
        draw.plainTitle(entry.cards, box.x + 43, box.y + 5, 20, draw.ink, .center);
        draw.plainTitle(signed(entry.value), box.x + 43, box.y + 26, 21, countColor(entry.value), .center);
    }
}

fn divide(x: f32, y: f32) void {
    rl.drawLineEx(.init(x - 9, y), .init(x + 9, y), 4, draw.white);
    rl.drawCircleV(.init(x, y - 9), 3, draw.white);
    rl.drawCircleV(.init(x, y + 9), 3, draw.white);
}

pub fn suggestedBet(game: *const Game) i32 {
    return game.clampBet(game.turn_seat, strategy.betUnits(game.trueCount()) * rules.min_bet);
}

pub fn guide(game: *Game, round_start: usize, count_before: i32) void {
    const human = if (game.actor()) |seat| game.seats[seat].control == .human else false;
    const count = game.trueCount();
    var buffer: [320]u8 = undefined;
    switch (game.phase) {
        .betting => if (human) {
            const headline = fmt("BET {d}", .{suggestedBet(game)});
            if (game.just_shuffled)
                say(headline, "Fresh cards, so the count starts at 0. Bet the minimum until you learn more.", .calm)
            else if (count >= 2)
                say(headline, fmt("The true count is {s}: many tens and aces are left. You have the edge, so bet more.", .{signed(count)}), .happy)
            else
                say(headline, fmt("The true count is {s}. Below +2 you have no real edge, so bet the minimum.", .{signed(count)}), .calm);
            return;
        },
        .insurance => if (human) {
            if (strategy.wantsInsurance(game))
                say("SAY YES", fmt("The true count is {s}. As a rule of thumb, insurance is worth it from +{d}: about 1 in 3 cards left is a ten.", .{ signed(count), strategy.insurance_at }), .happy)
            else
                say("SAY NO", fmt("Only take insurance at a true count of +{d} or more. It is {s} now, so insurance usually loses money.", .{ strategy.insurance_at, signed(count) }), .calm);
            return;
        },
        .playing => if (human) {
            const advice = strategy.advise(game);
            const headline = fmt("{s}!", .{strategy.moveName(advice.move)});
            say(headline, strategy.explain(game, advice, &buffer), if (advice.move == advice.book) .calm else .happy);
            return;
        },
        .settled => {
            const seen = tally(game.shoe[round_start..game.next_card]);
            say(fmt("COUNT: {s}", .{signed(game.running_count)}), fmt("This round showed {d} low cards and {d} high cards, so the count went from {s} to {s}.", .{
                seen.low, seen.high, signed(count_before), signed(game.running_count),
            }), .calm);
            return;
        },
        else => {},
    }
    say("COUNT ALONG", "Low cards (2 to 6) add 1. Tens, faces and aces take 1 away. 7, 8 and 9 change nothing.", .calm);
}

const Tally = struct { low: usize = 0, high: usize = 0 };

fn tally(cards: []const rules.Card) Tally {
    var result: Tally = .{};
    for (cards) |card| switch (card.hiLo()) {
        1 => result.low += 1,
        -1 => result.high += 1,
        else => {},
    };
    return result;
}

pub const Note = struct {
    buffer: [320]u8 = undefined,
    len: usize = 0,

    pub fn text(note: *const Note) []const u8 {
        return note.buffer[0..note.len];
    }

    pub fn explain(note: *Note, game: *Game, advice: strategy.Advice) void {
        note.len = strategy.explain(game, advice, &note.buffer).len;
    }
};

pub const Quiz = struct {
    open: bool = false,
    answered: bool = false,
    guess: i32 = 0,
    asked: usize = 0,
    correct: usize = 0,
    lesson: Note = .{},

    pub fn start(quiz: *Quiz, count_before: i32) void {
        quiz.open = true;
        quiz.answered = false;
        quiz.guess = count_before;
    }

    pub fn render(quiz: *Quiz, game: *const Game, round_start: usize, count_before: i32) bool {
        const answer = game.running_count;
        const right = quiz.guess == answer;
        rl.drawRectangleRec(.init(-2000, -2000, 6000, 6000), draw.fade(draw.ink, 0.72));
        draw.panel(.init(290, 120, 700, 470), draw.cream);
        const mood: draw.Mood = if (!quiz.answered) .calm else if (right) .happy else .sad;
        draw.avatar(.owl, .init(640, 118), 58, mood);
        if (!quiz.answered) {
            draw.title("WHAT IS THE RUNNING COUNT?", 640, 200, 38, draw.yellow, .center);
            draw.text(fmt("It was {s} before this round.", .{signed(count_before)}), 640, 252, 22, draw.ink, .center);
            if (draw.button(.init(420, 316, 100, 100), "-", draw.red, .{ .size = 60, .key = .left })) quiz.guess -= 1;
            draw.title(signed(quiz.guess), 640, 310, 100, draw.white, .center);
            if (draw.button(.init(760, 316, 100, 100), "+", draw.green, .{ .size = 60, .key = .right })) quiz.guess += 1;
            if (draw.button(.init(530, 480, 220, 76), "CHECK", draw.blue, .{ .size = 34, .key = .enter, .pulse = true })) {
                quiz.answered = true;
                quiz.asked += 1;
                if (quiz.guess == answer) {
                    quiz.correct += 1;
                    draw.burst(.init(640, 200));
                }
            }
            return false;
        }

        const headline = if (right) "CORRECT!" else fmt("NOT QUITE: IT IS {s}", .{signed(answer)});
        draw.title(headline, 640, 196, 42, if (right) draw.green else draw.red, .center);
        renderCards(game.shoe[round_start..game.next_card]);
        const seen = tally(game.shoe[round_start..game.next_card]);
        draw.text(fmt("{s} before,  +{d} low cards,  -{d} high cards  =  {s}", .{ signed(count_before), seen.low, seen.high, signed(answer) }), 640, 384, 24, draw.ink, .center);
        _ = draw.wrapped(quiz.lesson.text(), 330, 424, 620, 18, draw.ink);
        draw.text(fmt("Your score: {d} of {d}", .{ quiz.correct, quiz.asked }), 330, 534, 20, draw.gray, .left);
        return draw.button(.init(530, 502, 220, 70), "GO ON", draw.green, .{ .size = 34, .key = .enter, .pulse = true });
    }

    fn renderCards(cards: []const rules.Card) void {
        const scale = 0.72;
        const gaps: f32 = @floatFromInt(@max(cards.len, 2) - 1);
        const step = @min(580 / gaps, 56);
        var x = 640 - step * gaps / 2;
        for ([_]i32{ 1, 0, -1 }) |group| for (cards) |card| {
            if (card.hiLo() != group) continue;
            draw.cardFace(card, .init(x, 292), scale, 1);
            badge(card, x - 13, 338, 0.85);
            x += step;
        };
    }
};

const Page = struct { title: [:0]const u8, body: []const u8 };

const pages = [_]Page{
    .{ .title = "THE GAME", .body = "Get closer to 21 than the dealer, but never go over.\nFaces are worth 10. An ace is worth 1 or 11.\n \nHIT: take a card.   STAND: stop.\nDOUBLE: double the bet and take exactly one card.\nSPLIT: turn a pair into two hands.\nFOLD: give up and get half of your bet back." },
    .{ .title = "WHY COUNT?", .body = "Cards that were dealt are gone until the next shuffle.\n \nMany tens and aces left? Good for you: you get more blackjacks, which pay extra, and the dealer goes over 21 more often.\n \nMany small cards left? Good for the dealer." },
    .{ .title = "THE RUNNING COUNT", .body = "Start at 0. Each time you see a card, change the count:" },
    .{ .title = "THE TRUE COUNT", .body = "A count of +6 means more when fewer cards are left.\nSo divide the running count by the number of decks left, and round down." },
    .{ .title = "USE THE COUNT", .body = "True count +1 or lower: bet the minimum.\nTrue count +2 or higher: bet more.\nTrue count +3 or higher: take insurance.\n \nThe count also changes some moves. The coach tells you when.\n \nYour edge stays small, about 1% at good counts, so you still lose many hands. Ready? Play with GUIDE first, then switch to QUIZ in the settings." },
};

pub const Lesson = struct {
    open: bool = false,
    page: usize = 0,

    pub fn render(lesson: *Lesson) void {
        rl.drawRectangleRec(.init(-2000, -2000, 6000, 6000), draw.fade(draw.ink, 0.7));
        draw.panel(.init(200, 90, 880, 540), draw.cream);
        draw.avatar(.owl, .init(300, 190), 62, .happy);
        const page = pages[lesson.page];
        draw.title(page.title, 392, 128, 52, draw.yellow, .left);
        const below = draw.wrapped(page.body, 394, 200, 640, 23, draw.ink);
        if (lesson.page == 2) runningCountExample(below + 20);
        if (lesson.page == 3) trueCountExample(below + 50);

        for (0..pages.len) |i| {
            const x = 640 + (@as(f32, @floatFromInt(i)) - 2) * 28;
            rl.drawCircleV(.init(x, 590), 9, draw.ink);
            if (i == lesson.page) rl.drawCircleV(.init(x, 590), 6, draw.yellow);
        }
        const last = lesson.page == pages.len - 1;
        if (draw.button(.init(230, 556, 160, 60), if (lesson.page == 0) "CLOSE" else "BACK", draw.navy, .{ .size = 26, .key = .left })) {
            if (lesson.page == 0) lesson.open = false else lesson.page -= 1;
        } else if (draw.button(.init(890, 556, 160, 60), if (last) "DONE" else "NEXT", draw.green, .{ .size = 26, .key = .right, .pulse = true })) {
            if (last) lesson.open = false else lesson.page += 1;
        } else if (rl.isKeyPressed(.escape)) lesson.open = false;
        if (!lesson.open) lesson.page = 0;
    }

    fn runningCountExample(y: f32) void {
        const groups = [_]struct { ranks: []const u8, label: [:0]const u8 }{
            .{ .ranks = &.{ 2, 3, 4, 5, 6 }, .label = "low: add 1" },
            .{ .ranks = &.{ 7, 8, 9 }, .label = "middle: nothing" },
            .{ .ranks = &.{ 10, 11, 12, 13, 1 }, .label = "high: take 1 away" },
        };
        var x: f32 = 268;
        for (groups) |group| {
            const span = @as(f32, @floatFromInt(group.ranks.len - 1)) * 50;
            for (group.ranks, 0..) |rank, i| {
                const card: rules.Card = .{ .rank = rank, .suit = @fromBackingInt(@intCast(i % 4)), .id = 0 };
                const card_x = x + @as(f32, @floatFromInt(i)) * 50;
                draw.cardFace(card, .init(card_x, y + 90), 0.9, 1);
                badge(card, card_x - 15, y + 140, 1);
            }
            draw.text(group.label, x + span / 2, y + 170, 22, draw.ink, .center);
            x += span + 98;
        }
    }

    fn trueCountExample(y: f32) void {
        const numbers = [_]struct { x: f32, value: [:0]const u8, label: [:0]const u8, color: rl.Color }{
            .{ .x = 420, .value = "+6", .label = "running count", .color = draw.green },
            .{ .x = 640, .value = "3", .label = "decks left", .color = draw.blue },
            .{ .x = 860, .value = "+2", .label = "true count", .color = draw.green },
        };
        for (numbers) |number| {
            draw.panel(.init(number.x - 65, y, 130, 104), number.color);
            draw.title(number.value, number.x, y + 20, 64, draw.white, .center);
            draw.text(number.label, number.x, y + 118, 22, draw.ink, .center);
        }
        rl.drawLineEx(.init(516, y + 52), .init(544, y + 52), 6, draw.ink);
        rl.drawCircleV(.init(530, y + 36), 5, draw.ink);
        rl.drawCircleV(.init(530, y + 68), 5, draw.ink);
        for ([_]f32{ 44, 60 }) |shift| rl.drawLineEx(.init(736, y + shift), .init(764, y + shift), 6, draw.ink);
    }
};
