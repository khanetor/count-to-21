const std = @import("std");
const rl = @import("raylib");
const draw = @import("draw.zig");
const rules = @import("count_to_21").game;

const Ai = @import("ai.zig").Ai;
const Decision = @import("ai.zig").Decision;
const Settings = @import("settings.zig").Settings;
const strategy = @import("count_to_21").strategy;
const coach = @import("coach.zig");

const Game = rules.Game;
const V = rl.Vector2;
const Rect = rl.Rectangle;
const fmt = draw.fmt;

pub const animals = [rules.max_seats]draw.Animal{ .fox, .frog, .panda, .cat, .bear };
pub const names = [rules.max_seats][:0]const u8{ "Rusty", "Hopper", "Bao", "Miso", "Bruno" };

const seat_x = [rules.max_seats]f32{ 140, 390, 640, 890, 1140 };
const seat_y = [rules.max_seats]f32{ 498, 556, 578, 556, 498 };
const cards_above_plate = 99;
const shoe_position: V = .init(868, 84);

const CardMotion = struct { position: V = shoe_position, flip: f32 = 0 };

pub const Table = struct {
    game: Game,
    motion: [rules.shoe_size]CardMotion = @splat(.{}),
    timer: f32 = 0,
    settled_for: f32 = 0,
    pending_bet: i32 = rules.min_bet,
    bettor: ?usize = null,
    asked: bool = false,
    think_time: f32 = 0,
    decision: ?Decision = null,
    said: [rules.max_seats]?Decision = @splat(null),
    said_age: [rules.max_seats]f32 = @splat(0),
    show_badges: bool = false,
    round_start: usize = 0,
    count_before: i32 = 0,
    quiz: coach.Quiz = .{},
    verdict: ?struct { right: bool, best: rules.Move, reason: coach.Note = .{} } = null,

    pub fn init(seed: u64, controls: [rules.max_seats]rules.Control) Table {
        return .{ .game = .init(seed, controls) };
    }

    pub fn seatName(table: *const Table, seat: usize) [:0]const u8 {
        if (table.game.seats[seat].control == .ai) return names[seat];
        var humans: usize = 0;
        var number: usize = 0;
        for (table.game.seats, 0..) |other, i| if (other.control == .human) {
            humans += 1;
            if (i <= seat) number += 1;
        };
        return if (humans == 1) "You" else fmt("Player {d}", .{number});
    }

    pub fn update(table: *Table, ai: *Ai, settings: *const Settings) void {
        const game = &table.game;
        const dt = rl.getFrameTime();
        table.timer -= dt;
        for (&table.said_age) |*age| age.* += dt;
        if (game.actor()) |seat| {
            if (game.seats[seat].control == .ai) table.updateAi(seat, ai, settings);
        }
        if (game.phase == .settled) {
            table.settled_for += dt;
        } else if (game.actor() == null and table.timer <= 0) {
            game.advance();
            table.timer = if (game.phase == .dealing) 0.24 else 0.75;
            if (game.phase == .settled) table.celebrate();
        }
        if (game.phase != .betting) {
            table.bettor = null;
        } else if (table.bettor != game.turn_seat) {
            table.bettor = game.turn_seat;
            const start = if (settings.coach == .guide) coach.suggestedBet(game) else game.seats[game.turn_seat].last_bet;
            table.pending_bet = game.clampBet(game.turn_seat, start);
        }
    }

    fn updateAi(table: *Table, seat: usize, ai: *Ai, settings: *const Settings) void {
        const game = &table.game;
        if (!table.asked) {
            ai.ask(game, settings.server(), settings.model.slice());
            table.asked = true;
            table.think_time = 0;
            table.decision = null;
        }
        table.think_time += rl.getFrameTime();
        if (table.decision == null) table.decision = ai.decide(game);
        const decision = table.decision orelse return;
        if (table.think_time < @as(f32, if (game.phase == .playing) 1 else 0.4)) return;
        table.asked = false;
        table.said[seat] = decision;
        table.said_age[seat] = 0;
        switch (decision.action) {
            .bet => |amount| game.bet(amount),
            .insure => |accept| game.insure(accept),
            .move => |move| table.play(move),
        }
    }

    pub fn askAgain(table: *Table) void {
        if (table.decision == null) table.asked = false;
    }

    fn play(table: *Table, move: rules.Move) void {
        table.game.play(move);
        table.timer = 0.75;
    }

    fn celebrate(table: *Table) void {
        table.settled_for = 0;
        for (table.game.seats, 0..) |seat, i| {
            if (seat.control == .human and seat.net > 0) draw.burst(.init(seat_x[i], seat_y[i] - 60));
        }
    }

    fn nextRound(table: *Table) void {
        table.game.startBetting();
        table.motion = @splat(.{});
        table.timer = 0;
        table.round_start = table.game.next_card;
        table.count_before = table.game.running_count;
        table.verdict = null;
        table.quiz.lesson.len = 0;
    }

    pub fn render(table: *Table, mode: coach.Mode) void {
        const quiz_was_open = table.quiz.open;
        const input = draw.input_enabled;
        draw.input_enabled = input and !quiz_was_open;
        table.renderTable(mode);
        draw.input_enabled = input;
        if (quiz_was_open and table.quiz.render(&table.game, table.round_start, table.count_before)) {
            table.quiz.open = false;
            table.nextRound();
        }
        draw.drawConfetti();
    }

    fn renderTable(table: *Table, mode: coach.Mode) void {
        draw.felt();
        table.show_badges = mode == .guide;
        table.renderDealer();
        for (0..rules.max_seats) |seat| {
            if (table.game.seats[seat].control != .empty) table.renderSeat(seat);
        }
        for (0..rules.max_seats) |seat| table.renderSpeech(seat);
        switch (mode) {
            .guide => coach.guide(&table.game, table.round_start, table.count_before),
            .quiz => table.renderVerdict(),
            .off => {},
        }
        if (mode != .off) coach.countPanel(&table.game, mode == .quiz);
        table.renderControls(mode);
    }

    fn renderVerdict(table: *Table) void {
        const verdict = table.verdict orelse {
            coach.say("YOU COUNT", "Keep the running count in your head. I hide it, and ask you for it after each round.", .calm);
            return;
        };
        const headline = if (verdict.right) "GOOD MOVE!" else fmt("{s} IS BETTER", .{strategy.moveName(verdict.best)});
        const reason = if (verdict.reason.len == 0) "The count changes this move. I explain it after you tell me the count." else verdict.reason.text();
        coach.say(headline, reason, if (verdict.right) .happy else .sad);
    }

    fn judgeMove(table: *Table, move: rules.Move) void {
        const advice = strategy.advise(&table.game);
        table.verdict = .{ .right = advice.move == move, .best = advice.move };
        const note = if (advice.followsCount()) &table.quiz.lesson else &table.verdict.?.reason;
        note.explain(&table.game, advice);
    }

    fn renderDealer(table: *Table) void {
        const game = &table.game;
        if (game.phase == .betting and game.just_shuffled) {
            draw.title("CARDS SHUFFLED", 640, 252, 40, draw.yellow, .center);
            draw.title("The count starts again at 0", 640, 298, 22, draw.white, .center);
        } else if (game.phase == .settled and game.dealer.isBlackjack()) {
            draw.title("DEALER HAS BLACKJACK", 640, 262, 34, draw.yellow, .center);
            draw.title("The round ends before anyone can play", 640, 302, 20, draw.white, .center);
        } else {
            draw.plainTitle("BLACKJACK PAYS 3 TO 2", 640, 268, 26, draw.fade(draw.white, 0.35), .center);
            draw.text("Dealer stands on all 17s", 640, 297, 17, draw.fade(draw.white, 0.35), .center);
        }

        const left: usize = game.cardsLeft();
        for (0..4) |i| {
            const shift: f32 = @floatFromInt(i * 4);
            const card: rules.Card = .{ .rank = 1, .suit = .spades, .id = 0 };
            draw.cardFace(card, .init(shoe_position.x + shift, shoe_position.y - shift), 0.8, 0);
        }
        draw.title(fmt("{d}", .{left}), shoe_position.x + 6, shoe_position.y + 46, 20, draw.white, .center);

        const lost = game.phase == .settled and game.dealer.isBust();
        draw.avatar(.penguin, .init(640, 62), 40, if (lost) .sad else .calm);
        table.renderHand(&game.dealer, .init(640, 176), 260, game.hole_hidden);
        if (game.dealer.len == 2 and !game.hole_hidden or game.dealer.len > 2) {
            totalBubble(&game.dealer, .init(640, 242));
        }
    }

    fn renderHand(table: *Table, hand: *const rules.Hand, center: V, max_width: f32, hide_second: bool) void {
        const cards = hand.cards();
        if (cards.len == 0) return;
        const gaps: f32 = @floatFromInt(cards.len - 1);
        const step = if (gaps == 0) 0 else @min(30, (max_width - draw.card_w) / gaps);
        const left = center.x - step * gaps / 2;
        for (cards, 0..) |card, i| {
            const target: V = .init(left + step * @as(f32, @floatFromInt(i)), center.y);
            table.renderCard(card, target, hide_second and i == 1);
        }
    }

    fn renderCard(table: *Table, card: rules.Card, target: V, hidden: bool) void {
        const dt = rl.getFrameTime();
        const motion = &table.motion[card.id];
        motion.position = motion.position.lerp(target, 1 - @exp(-13 * dt));
        const near = motion.position.distance(target) < 90;
        if (near and !hidden) motion.flip = @min(motion.flip + dt * 4.5, 1);
        const lift = @sin(motion.flip * std.math.pi) * 0.12;
        draw.cardFace(card, motion.position, 1 + lift, motion.flip);
        if (table.show_badges and motion.flip > 0.5) {
            const pop = @sin(motion.flip * std.math.pi) * 0.9;
            coach.badge(card, motion.position.x - 18, motion.position.y + 31, 0.85 + pop);
        }
    }

    fn renderSeat(table: *Table, index: usize) void {
        const game = &table.game;
        const seat = &game.seats[index];
        const x = seat_x[index];
        const y = seat_y[index];
        const acting = game.actor() == index;
        const time: f32 = @floatCast(rl.getTime());

        const plate: Rect = .init(x - 98, y - 25, 196, 50);
        if (acting) draw.round(draw.grow(plate, 9 + 2 * @sin(time * 6)), 30, draw.fade(draw.yellow, 0.9));
        draw.round(draw.grow(plate, 4), 26, draw.ink);
        draw.round(plate, 24, if (seat.control == .human) draw.blue else draw.navy);
        draw.round(.init(plate.x + 8, plate.y + 4, plate.width - 16, 17), 10, draw.fade(draw.white, 0.14));
        const mood: draw.Mood = if (game.phase != .settled or seat.net == 0) .calm else if (seat.net > 0) .happy else .sad;
        draw.avatar(animals[index], .init(x - 78, y - 4), 30, mood);
        draw.title(table.seatName(index), x - 38, y - 23, 20, draw.white, .left);
        draw.chip(.init(x - 28, y + 11), 8, draw.yellow, "");
        draw.title(fmt("{d}", .{seat.chips}), x - 14, y + 1, 19, draw.yellow, .left);

        const cards_y = y - cards_above_plate;
        const hands = seat.activeHands();
        for (hands, 0..) |*hand, i| {
            const split = hands.len == 2;
            const hand_x = if (split) x + (@as(f32, @floatFromInt(i)) - 0.5) * 122 else x;
            const active = game.phase == .playing and acting and game.turn_hand == i;
            if (split and active) draw.round(.init(hand_x - 59, cards_y - 53, 118, 106), 16, draw.fade(draw.yellow, 0.55));
            table.renderHand(hand, .init(hand_x, cards_y), if (split) 112 else 190, false);
            if (hand.len > 1) totalBubble(hand, .init(hand_x, cards_y + 58));
            const bet_y = cards_y - 66;
            if (hand.outcome) |outcome| {
                table.renderOutcome(outcome, hand, .init(hand_x, bet_y - 4), i);
            } else {
                draw.chip(.init(hand_x - 20, bet_y), 13, if (hand.doubled) draw.purple else draw.red, "");
                draw.title(fmt("{d}", .{hand.bet}), hand_x, bet_y - 11, 22, draw.white, .left);
            }
        }
        if (seat.insurance > 0) {
            const paid = if (game.phase == .settled and game.dealer.isBlackjack()) seat.insurance * 2 else -seat.insurance;
            const label = if (game.phase == .settled) fmt("insurance {s}", .{coach.signed(paid)}) else fmt("insurance {d}", .{seat.insurance});
            draw.title(label, x, cards_y - 112, 17, draw.white, .center);
        }
        if (acting and seat.control == .human) {
            const top = if (hands.len == 0 and game.phase == .betting) y - 46 else cards_y - 100;
            draw.arrow(x, top + 6 * @sin(time * 7));
        }
    }

    fn renderSpeech(table: *Table, seat: usize) void {
        const game = &table.game;
        if (game.seats[seat].control != .ai) return;
        const thinking = game.actor() == seat;
        const spoken = if (table.said_age[seat] < 1.5) table.said[seat] else null;
        const label = if (thinking and spoken == null)
            ([_][:0]const u8{ ".", "..", "..." })[@intFromFloat(@mod(rl.getTime() * 3, 3))]
        else if (spoken) |decision| switch (decision.action) {
            .bet => return,
            .insure => |accept| if (accept) "INSURE" else "NO THANKS",
            .move => |move| fmt("{s}", .{strategy.moveName(move)}),
        } else return;
        const confidence = if (spoken) |decision| decision.confidence else null;
        const note = if (confidence) |c| fmt("{d:.0}% sure", .{c * 100}) else "";
        const w = @max(draw.titleWidth(label, 24), draw.textWidth(note, 15), 34) + 28;
        const h: f32 = if (confidence == null) 40 else 56;
        const x = seat_x[seat];
        const y = seat_y[seat] - @as(f32, if (game.seats[seat].hand_count == 0) 32 else cards_above_plate + 80);
        const rect: Rect = .init(x - w / 2, y - h - 14, w, h);
        draw.round(draw.grow(rect, 4), 18, draw.ink);
        draw.arrow(x, y - 8);
        draw.round(rect, 14, draw.yellow);
        draw.title(label, rect.x + w / 2, rect.y + 7, 24, draw.white, .center);
        if (confidence != null) draw.text(note, rect.x + w / 2, rect.y + 35, 15, draw.ink, .center);
    }

    fn totalBubble(hand: *const rules.Hand, center: V) void {
        const total = hand.total();
        const label = if (hand.isBust())
            "BUST"
        else if (hand.isBlackjack())
            "BLACKJACK"
        else if (hand.isSoft() and total < 21)
            fmt("{d} / {d}", .{ total - 10, total })
        else
            fmt("{d}", .{total});
        const color = if (hand.isBust()) draw.red else if (total == 21) draw.orange else draw.ink;
        const w = draw.titleWidth(label, 20) + 22;
        draw.round(.init(center.x - w / 2 - 3, center.y - 15, w + 6, 30), 15, draw.ink);
        draw.round(.init(center.x - w / 2, center.y - 12, w, 24), 12, color);
        draw.plainTitle(label, center.x, center.y - 10, 20, draw.white, .center);
    }

    fn renderOutcome(table: *Table, outcome: rules.Outcome, hand: *const rules.Hand, center: V, order: usize) void {
        const t = std.math.clamp(table.settled_for * 3 - @as(f32, @floatFromInt(order)) * 0.5, 0, 1);
        if (t == 0) return;
        const overshoot = 1 + 2.7 * std.math.pow(f32, t - 1, 3) + 1.7 * std.math.pow(f32, t - 1, 2);
        const half = @divTrunc(hand.bet, 2);
        const label = switch (outcome) {
            .win => fmt("+{d}", .{hand.bet}),
            .blackjack => fmt("+{d}", .{hand.bet + half}),
            .lose => fmt("-{d}", .{hand.bet}),
            .surrender => fmt("-{d}", .{half}),
            .push => "PUSH",
        };
        const color = switch (outcome) {
            .win, .blackjack => draw.green,
            .lose, .surrender => draw.red,
            .push => draw.gray,
        };
        const size = 34 * overshoot;
        const w = draw.titleWidth(label, size) + 26;
        const rect: Rect = .init(center.x - w / 2, center.y - size * 0.7, w, size * 1.4);
        draw.round(draw.grow(rect, 4), 16, draw.ink);
        draw.round(rect, 13, color);
        draw.title(label, center.x, center.y - size / 2, size, draw.white, .center);
    }

    fn renderControls(table: *Table, mode: coach.Mode) void {
        const game = &table.game;
        rl.drawRectangleRec(.init(-2000, 622, 5280, 500), draw.fade(draw.ink, 0.6));
        const seat = game.actor() orelse {
            if (game.phase == .settled and table.settled_for > 0.6) {
                if (draw.button(.init(530, 634, 220, 68), "NEXT ROUND", draw.green, .{ .size = 30, .key = .enter, .pulse = true })) {
                    if (mode == .quiz) table.quiz.start(table.count_before) else table.nextRound();
                }
            }
            return;
        };
        if (game.seats[seat].control != .human) return;
        switch (game.phase) {
            .betting => table.renderBetting(seat),
            .insurance => {
                draw.title(fmt("{s}: insurance for {d}?", .{ table.seatName(seat), @divExact(game.actingHand().bet, 2) }), 630, 652, 26, draw.white, .right);
                if (draw.button(.init(650, 634, 150, 68), "YES", draw.green, .{ .key = .y, .hint = "Y" })) {
                    game.insure(true);
                } else if (draw.button(.init(816, 634, 150, 68), "NO", draw.red, .{ .key = .n, .hint = "N" })) {
                    game.insure(false);
                }
            },
            else => table.renderMoves(mode),
        }
    }

    fn renderBetting(table: *Table, seat: usize) void {
        const game = &table.game;
        const name = table.seatName(seat);
        const prompt = if (std.mem.eql(u8, name, "You")) "Place your bet" else fmt("{s}, place your bet", .{name});
        draw.title(prompt, 136, 656, 23, draw.white, .left);
        const chips = [_]struct { amount: i32, color: rl.Color }{
            .{ .amount = 10, .color = draw.blue },
            .{ .amount = 50, .color = draw.red },
            .{ .amount = 100, .color = draw.purple },
        };
        for (chips, 0..) |option, i| {
            const center: V = .init(444 + @as(f32, @floatFromInt(i)) * 80, 668);
            const rect: Rect = .init(center.x - 34, center.y - 34, 68, 68);
            const hovered = draw.input_enabled and rl.checkCollisionPointRec(draw.mouse, rect);
            draw.chip(center, if (hovered) 36 else 32, option.color, fmt("{d}", .{option.amount}));
            if (draw.clicked(rect)) table.pending_bet = game.clampBet(seat, table.pending_bet + option.amount);
        }
        if (draw.button(.init(658, 640, 106, 58), "CLEAR", draw.gray, .{ .size = 22 })) table.pending_bet = rules.min_bet;
        draw.chip(.init(806, 668), 22, draw.yellow, "");
        draw.title(fmt("{d}", .{table.pending_bet}), 836, 649, 38, draw.white, .left);
        if (draw.button(.init(938, 636, 180, 68), "DEAL", draw.green, .{ .size = 32, .key = .enter, .pulse = true })) game.bet(table.pending_bet);
    }

    fn renderMoves(table: *Table, mode: coach.Mode) void {
        const game = &table.game;
        const Option = struct { move: rules.Move, label: [:0]const u8, color: rl.Color, key: rl.KeyboardKey, hint: [:0]const u8 };
        const options = [_]Option{
            .{ .move = .hit, .label = "HIT", .color = draw.green, .key = .h, .hint = "H" },
            .{ .move = .stand, .label = "STAND", .color = draw.red, .key = .s, .hint = "S" },
            .{ .move = .double, .label = "DOUBLE", .color = draw.purple, .key = .d, .hint = "D" },
            .{ .move = .split, .label = "SPLIT", .color = draw.blue, .key = .p, .hint = "P" },
            .{ .move = .surrender, .label = "FOLD", .color = draw.orange, .key = .f, .hint = "F" },
        };
        const best = if (mode == .guide) strategy.advise(game).move else null;
        var chosen: ?rules.Move = null;
        for (options, 0..) |option, i| {
            const rect: Rect = .init(236 + @as(f32, @floatFromInt(i)) * 164, 634, 150, 68);
            if (draw.button(rect, option.label, option.color, .{
                .size = 28,
                .enabled = game.isLegal(option.move),
                .pulse = best == option.move,
                .key = option.key,
                .hint = option.hint,
            })) chosen = option.move;
        }
        if (chosen) |move| {
            if (mode == .quiz) table.judgeMove(move);
            table.play(move);
        }
    }
};
