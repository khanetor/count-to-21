const std = @import("std");
const rules = @import("game.zig");

const Game = rules.Game;
const Hand = rules.Hand;
const Move = rules.Move;

const Situation = struct {
    total: u32,
    soft: bool,
    pair: ?u8,
    up: u8,
    can_double: bool,
    can_split: bool,
    can_surrender: bool,
};

const IndexPlay = struct { total: u32, up: u8, at: i32 };

const stand_plays = [_]IndexPlay{
    .{ .total = 16, .up = 10, .at = 0 },
    .{ .total = 16, .up = 9, .at = 5 },
    .{ .total = 15, .up = 10, .at = 4 },
    .{ .total = 13, .up = 2, .at = -1 },
    .{ .total = 13, .up = 3, .at = -2 },
    .{ .total = 12, .up = 2, .at = 3 },
    .{ .total = 12, .up = 3, .at = 2 },
    .{ .total = 12, .up = 4, .at = 0 },
    .{ .total = 12, .up = 5, .at = -2 },
    .{ .total = 12, .up = 6, .at = -1 },
};

const double_plays = [_]IndexPlay{
    .{ .total = 11, .up = 11, .at = 1 },
    .{ .total = 10, .up = 10, .at = 4 },
    .{ .total = 10, .up = 11, .at = 4 },
    .{ .total = 9, .up = 2, .at = 1 },
    .{ .total = 9, .up = 7, .at = 3 },
};

const surrender_plays = [_]IndexPlay{
    .{ .total = 15, .up = 9, .at = 2 },
    .{ .total = 15, .up = 10, .at = 0 },
    .{ .total = 15, .up = 11, .at = 1 },
    .{ .total = 14, .up = 10, .at = 3 },
};

const ten_split_plays = [_]IndexPlay{
    .{ .total = 20, .up = 5, .at = 5 },
    .{ .total = 20, .up = 6, .at = 4 },
};

pub const insurance_at = 3;

fn indexed(plays: []const IndexPlay, total: u32, up: u8, true_count: ?i32) ?bool {
    const count = true_count orelse return null;
    for (plays) |play| {
        if (play.total == total and play.up == up) return count >= play.at;
    }
    return null;
}

fn between(value: u8, low: u8, high: u8) bool {
    return value >= low and value <= high;
}

fn shouldSurrender(s: Situation, count: ?i32) bool {
    if (s.soft or s.pair == 8 and s.can_split) return false;
    return indexed(&surrender_plays, s.total, s.up, count) orelse
        (s.total == 16 and s.up >= 9 or s.total == 15 and s.up == 10);
}

fn shouldSplit(pair: u8, up: u8, count: ?i32) bool {
    return switch (pair) {
        1, 8 => true,
        2, 3, 7 => up <= 7,
        4 => between(up, 5, 6),
        6 => up <= 6,
        9 => up <= 9 and up != 7,
        10 => indexed(&ten_split_plays, 20, up, count) orelse false,
        else => false,
    };
}

fn shouldDouble(s: Situation, count: ?i32) bool {
    if (s.soft) return switch (s.total) {
        13, 14 => between(s.up, 5, 6),
        15, 16 => between(s.up, 4, 6),
        17, 18 => between(s.up, 3, 6),
        else => false,
    };
    return indexed(&double_plays, s.total, s.up, count) orelse switch (s.total) {
        9 => between(s.up, 3, 6),
        10 => s.up <= 9,
        11 => s.up <= 10,
        else => false,
    };
}

fn shouldStand(s: Situation, count: ?i32) bool {
    if (s.soft) return s.total >= 19 or s.total == 18 and s.up <= 8;
    return indexed(&stand_plays, s.total, s.up, count) orelse
        (s.total >= 17 or s.total >= 13 and s.up <= 6 or s.total == 12 and between(s.up, 4, 6));
}

fn choose(s: Situation, count: ?i32) Move {
    if (s.can_surrender and shouldSurrender(s, count)) return .surrender;
    if (s.can_split and shouldSplit(s.pair.?, s.up, count)) return .split;
    if (s.can_double and shouldDouble(s, count)) return .double;
    return if (shouldStand(s, count)) .stand else .hit;
}

fn upValue(game: *const Game) u8 {
    const value = game.upcard().value();
    return if (value == 1) 11 else value;
}

fn situation(game: *Game) Situation {
    const hand = game.actingHand();
    return .{
        .total = hand.total(),
        .soft = hand.isSoft(),
        .pair = if (hand.isPair()) hand.buffer[0].value() else null,
        .up = upValue(game),
        .can_double = game.isLegal(.double),
        .can_split = game.isLegal(.split),
        .can_surrender = game.isLegal(.surrender),
    };
}

pub const Advice = struct {
    move: Move,
    book: Move,
    threshold: i32 = 0,

    pub fn followsCount(advice: Advice) bool {
        return advice.move != advice.book;
    }
};

pub fn advise(game: *Game) Advice {
    const s = situation(game);
    const move = choose(s, game.trueCount());
    const book = choose(s, null);
    if (move == book) return .{ .move = move, .book = book };
    const plays: []const IndexPlay = if (move == .surrender or book == .surrender)
        &surrender_plays
    else if (move == .split or book == .split)
        &ten_split_plays
    else if (move == .double or book == .double)
        &double_plays
    else
        &stand_plays;
    const threshold = for (plays) |play| {
        if (play.total == s.total and play.up == s.up) break play.at;
    } else unreachable;
    return .{ .move = move, .book = book, .threshold = threshold };
}

pub fn wantsInsurance(game: *const Game) bool {
    return game.trueCount() >= insurance_at;
}

pub fn betUnits(true_count: i32) i32 {
    return switch (@max(1, @min(true_count, 5))) {
        1 => 1,
        2 => 2,
        3 => 4,
        4 => 6,
        else => 8,
    };
}

fn percent(part: u32, whole: u32) u32 {
    return (part * 100 + whole / 2) / whole;
}

fn sum(counts: [11]u32) u32 {
    var total: u32 = 0;
    for (counts) |count| total += count;
    return total;
}

pub fn tensPercent(game: *const Game) u32 {
    const counts = game.unseenByValue();
    return percent(counts[10], sum(counts));
}

pub fn bustPercent(game: *const Game, hand: *const Hand) u32 {
    if (hand.isSoft()) return 0;
    const counts = game.unseenByValue();
    var bust: u32 = 0;
    for (counts, 0..) |count, value| {
        if (hand.total() + value > 21) bust += count;
    }
    return percent(bust, sum(counts));
}

pub fn moveName(move: Move) []const u8 {
    return switch (move) {
        .hit => "HIT",
        .stand => "STAND",
        .double => "DOUBLE",
        .split => "SPLIT",
        .surrender => "FOLD",
    };
}

fn upName(game: *const Game) []const u8 {
    const names = [_][]const u8{ "an ace", "a 2", "a 3", "a 4", "a 5", "a 6", "a 7", "an 8", "a 9", "a 10", "a jack", "a queen", "a king" };
    return names[game.upcard().rank - 1];
}

pub fn explain(game: *Game, advice: Advice, buffer: []u8) []const u8 {
    const hand = game.actingHand();
    const total = hand.total();
    const up = upName(game);
    const up_bare = up[std.mem.findScalar(u8, up, ' ').? + 1 ..];
    const up_value = upValue(game);
    const bust = bustPercent(game, hand);
    const tens = tensPercent(game);
    var writer: std.Io.Writer = .fixed(buffer);
    const out = &writer;

    if (advice.followsCount()) {
        const above = game.trueCount() >= advice.threshold;
        out.print("The book says {s}, but {s} is better at a true count {s} {s}{d}. ", .{
            moveName(advice.book),
            moveName(advice.move),
            if (above) "of at least" else "below",
            if (advice.threshold > 0) "+" else "",
            advice.threshold,
        }) catch {};
        (switch (advice.move) {
            .hit => out.print("Fewer tens than usual are left, so a hit busts only {d}% of the time.", .{bust}),
            .stand => out.print("A hit busts {d}% of the time, and each ten that is left makes it worse.", .{bust}),
            .double => out.print("{d}% of the cards left are tens, so one card often makes a strong hand.", .{tens}),
            .split => out.print("The dealer busts often now, so two strong hands earn more than one.", .{}),
            .surrender => out.print("The dealer's hand is likely strong. Save half your bet.", .{}),
        }) catch {};
        return writer.buffered();
    }

    (switch (advice.move) {
        .hit => if (total <= 11)
            out.print("You cannot bust with {d}. Take a free card.", .{total})
        else if (hand.isSoft())
            out.print("Your ace can count as 1, so one card cannot bust you. Try to improve.", .{})
        else if (total == 12 and up_value <= 3)
            out.print("12 is a special case. Only a ten busts you, which is {d}% of the time, and the dealer's {s} is not weak enough to wait for a bust.", .{ bust, up_bare })
        else
            out.print("The dealer's {s} is strong and likely makes 17 or more. A hit busts {d}% of the time, but standing on {d} loses more often.", .{ up_bare, bust, total }),
        .stand => if (hand.isSoft())
            out.print("Soft {d} is already good against {s}. Keep it.", .{ total, up })
        else if (total >= 17)
            out.print("{d} is a good total. A hit busts {d}% of the time.", .{ total, bust })
        else
            out.print("The dealer's {s} is weak and may bust. A hit busts you {d}% of the time, so let the dealer take the risk.", .{ up_bare, bust }),
        .double => if (hand.isSoft())
            out.print("The dealer's {s} is weak and one card cannot bust you. Good time to bet more.", .{up_bare})
        else
            out.print("{d} is a great start and {d}% of the cards left are tens. Double the bet and take one card.", .{ total, tens }),
        .split => switch (hand.buffer[0].value()) {
            1 => out.print("Two aces make two hands that each start with 11. Always split them.", .{}),
            8 => out.print("16 is the worst total. Two hands that start with 8 do better. Always split them.", .{}),
            else => out.print("Against {s}, two hands that start with {d} do better than one {d}.", .{ up, hand.buffer[0].value(), total }),
        },
        .surrender => out.print("{d} against {s} wins less than 1 time in 4. Give up half the bet and save the rest.", .{ total, up }),
    }) catch {};
    return writer.buffered();
}

const testing = std.testing;

const Odds = struct {
    const p: [11]f64 = .{ 0, 1, 1, 1, 1, 1, 1, 1, 1, 1, 4 };

    fn value(hard: u32, ace: bool) u32 {
        return if (ace and hard <= 11) hard + 10 else hard;
    }

    fn dealer(hard: u32, ace: bool, first: bool, weight: f64, out: *[6]f64) void {
        const total = value(hard, ace);
        if (total >= 17) {
            out[if (total > 21) 5 else total - 17] += weight;
            return;
        }
        var mass: f64 = 0;
        for (1..11) |card| {
            if (first and (hard == 1 and card == 10 or hard == 10 and card == 1)) continue;
            mass += p[card];
        }
        for (1..11) |card| {
            if (first and (hard == 1 and card == 10 or hard == 10 and card == 1)) continue;
            dealer(hard + @as(u32, @intCast(card)), ace or card == 1, false, weight * p[card] / mass, out);
        }
    }

    fn stand(total: u32, d: *const [6]f64) f64 {
        if (total > 21) return -1;
        var ev = d[5];
        for (d[0..5], 17..) |chance, t| {
            if (total > t) ev += chance else if (total < t) ev -= chance;
        }
        return ev;
    }

    fn hit(hard: u32, ace: bool, d: *const [6]f64) f64 {
        var ev: f64 = 0;
        for (1..11) |card| {
            const next = hard + @as(u32, @intCast(card));
            ev += p[card] / 13 * if (next > 21) -1 else best(next, ace or card == 1, d);
        }
        return ev;
    }

    fn best(hard: u32, ace: bool, d: *const [6]f64) f64 {
        const keep = stand(value(hard, ace), d);
        return if (hard >= 18) keep else @max(keep, hit(hard, ace, d));
    }

    fn double(hard: u32, ace: bool, d: *const [6]f64) f64 {
        var ev: f64 = 0;
        for (1..11) |card| ev += p[card] / 13 * stand(value(hard + @as(u32, @intCast(card)), ace or card == 1), d);
        return ev * 2;
    }

    fn split(card: u32, d: *const [6]f64) f64 {
        var ev: f64 = 0;
        for (1..11) |next| {
            const hard = card + @as(u32, @intCast(next));
            const ace = card == 1 or next == 1;
            ev += p[next] / 13 * if (card == 1) stand(value(hard, ace), d) else @max(best(hard, ace, d), double(hard, ace, d));
        }
        return ev * 2;
    }
};

test "the book matches computed expected values" {
    for (2..12) |up_index| {
        const up: u8 = @intCast(up_index);
        const up_hard: u32 = if (up == 11) 1 else up;
        var d: [6]f64 = @splat(0);
        Odds.dealer(up_hard, up == 11, true, 1, &d);
        for (1..11) |a| for (a..11) |b| {
            const hard: u32 = @intCast(a + b);
            const ace = a == 1;
            const total = Odds.value(hard, ace);
            if (total == 21) continue;
            const s: Situation = .{
                .total = total,
                .soft = ace,
                .pair = if (a == b) @intCast(a) else null,
                .up = up,
                .can_double = true,
                .can_split = a == b,
                .can_surrender = true,
            };
            const values: std.EnumArray(Move, f64) = .init(.{
                .hit = Odds.hit(hard, ace, &d),
                .stand = Odds.stand(total, &d),
                .double = Odds.double(hard, ace, &d),
                .split = if (a == b) Odds.split(@intCast(a), &d) else -9,
                .surrender = -0.5,
            });
            var best: f64 = -9;
            for (values.values) |value| best = @max(best, value);
            const chosen = values.get(choose(s, null));
            if (best - chosen > 0.008) {
                std.debug.print("{d},{d} against {d}: chose {t} {d:.4}, best {d:.4}\n", .{ a, b, up, choose(s, null), chosen, best });
                return error.TestUnexpectedResult;
            }
        };
    }
}

fn expectReason(game: *Game, move: Move, wanted: []const u8) !void {
    var buffer: [320]u8 = undefined;
    const advice = advise(game);
    try testing.expectEqual(move, advice.move);
    const reason = explain(game, advice, &buffer);
    if (std.mem.find(u8, reason, wanted) == null) {
        std.debug.print("reason: {s}\n", .{reason});
        return error.TestUnexpectedResult;
    }
}

test "the count changes the play, and the reason names the threshold" {
    var game = rules.testGame(&.{ 10, 10, 4, 7, 2 });
    game.play(.hit);
    game.running_count = 0;
    try expectReason(&game, .stand, "The book says HIT, but STAND is better at a true count of at least 0.");
    game.running_count = -6;
    try expectReason(&game, .hit, "The dealer's 10 is strong");

    game = rules.testGame(&.{ 10, 10, 5, 7 });
    try expectReason(&game, .hit, "The book says FOLD, but HIT is better at a true count below 0.");
    game = rules.testGame(&.{ 5, 1, 6, 7 });
    game.insure(false);
    game.running_count = 6;
    try expectReason(&game, .double, "DOUBLE is better at a true count of at least +1.");
    game = rules.testGame(&.{ 10, 6, 10, 7 });
    game.running_count = 24;
    try expectReason(&game, .split, "SPLIT is better at a true count of at least +4.");
}

test "a weak dealer card is never called strong" {
    var game = rules.testGame(&.{ 10, 2, 2, 7 });
    try expectReason(&game, .hit, "12 is a special case.");
}

test "eights fold only when they cannot be split" {
    var game = rules.testGame(&.{ 8, 10, 8, 7 });
    try testing.expectEqual(Move.split, advise(&game).move);
    game.seats[0].chips = 0;
    try testing.expectEqual(Move.surrender, advise(&game).move);
}

test "bust chance counts exactly the unseen cards, hole card included" {
    var game = rules.testGame(&.{ 10, 6, 6, 7 });
    for (game.shoe[4..], 0..) |*card, i| card.rank = if (i < 100) 5 else 6;
    game.next_card = 4;
    try testing.expectEqual(percent(209, 309), bustPercent(&game, game.actingHand()));
    game.hole_hidden = false;
    try testing.expectEqual(percent(208, 308), bustPercent(&game, game.actingHand()));
    try testing.expectEqual(0, bustPercent(&game, &rules.testHand(&.{ 1, 5 })));
}

test "bets grow with the count" {
    try testing.expectEqual(1, betUnits(-4));
    try testing.expectEqual(1, betUnits(1));
    try testing.expectEqual(4, betUnits(3));
    try testing.expectEqual(8, betUnits(9));
}
