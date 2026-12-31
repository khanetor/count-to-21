const std = @import("std");

pub const decks = 6;
pub const shoe_size = decks * 52;
pub const cut_card = shoe_size / 4;
pub const max_seats = 5;
pub const min_bet = 10;
pub const max_bet = 500;
pub const start_chips = 1000;

pub const Suit = enum(u2) { spades, hearts, clubs, diamonds };

pub const Card = struct {
    rank: u8,
    suit: Suit,
    id: u16,

    pub fn value(card: Card) u8 {
        return @min(card.rank, 10);
    }

    pub fn hiLo(card: Card) i32 {
        return switch (card.rank) {
            2...6 => 1,
            7...9 => 0,
            else => -1,
        };
    }
};

pub const Outcome = enum { win, lose, push, blackjack, surrender };

pub const Hand = struct {
    buffer: [22]Card = undefined,
    len: usize = 0,
    bet: i32 = 0,
    doubled: bool = false,
    from_split: bool = false,
    surrendered: bool = false,
    done: bool = false,
    outcome: ?Outcome = null,

    pub fn cards(hand: *const Hand) []const Card {
        return hand.buffer[0..hand.len];
    }

    fn add(hand: *Hand, card: Card) void {
        hand.buffer[hand.len] = card;
        hand.len += 1;
    }

    fn hardTotal(hand: *const Hand) u32 {
        var sum: u32 = 0;
        for (hand.cards()) |card| sum += card.value();
        return sum;
    }

    pub fn isSoft(hand: *const Hand) bool {
        const has_ace = for (hand.cards()) |card| {
            if (card.rank == 1) break true;
        } else false;
        return has_ace and hand.hardTotal() <= 11;
    }

    pub fn total(hand: *const Hand) u32 {
        return hand.hardTotal() + @as(u32, if (hand.isSoft()) 10 else 0);
    }

    pub fn isBust(hand: *const Hand) bool {
        return hand.total() > 21;
    }

    pub fn isBlackjack(hand: *const Hand) bool {
        return hand.len == 2 and hand.total() == 21 and !hand.from_split;
    }

    pub fn isPair(hand: *const Hand) bool {
        return hand.len == 2 and hand.buffer[0].value() == hand.buffer[1].value();
    }

    fn isLive(hand: *const Hand) bool {
        return !hand.isBust() and !hand.surrendered and !hand.isBlackjack();
    }
};

pub const Control = enum { empty, human, ai };

pub const Seat = struct {
    control: Control = .empty,
    chips: i32 = start_chips,
    last_bet: i32 = min_bet,
    hands: [2]Hand = .{ .{}, .{} },
    hand_count: usize = 0,
    insurance: i32 = 0,
    net: i32 = 0,

    pub fn activeHands(seat: *Seat) []Hand {
        return seat.hands[0..seat.hand_count];
    }
};

pub const Phase = enum { betting, dealing, insurance, playing, dealer, settled };
pub const Move = enum { hit, stand, double, split, surrender };

pub const Game = struct {
    seats: [max_seats]Seat,
    dealer: Hand = .{},
    hole_hidden: bool = false,
    shoe: [shoe_size]Card = undefined,
    next_card: usize = 0,
    running_count: i32 = 0,
    phase: Phase = .betting,
    turn_seat: usize = 0,
    turn_hand: usize = 0,
    deal_step: usize = 0,
    round: usize = 0,
    just_shuffled: bool = false,
    prng: std.Random.DefaultPrng,

    pub fn init(seed: u64, controls: [max_seats]Control) Game {
        var game: Game = .{ .seats = undefined, .prng = .init(seed) };
        for (&game.seats, controls) |*seat, control| seat.* = .{ .control = control };
        for (&game.shoe, 0..) |*card, i| card.* = .{
            .rank = @intCast(i % 13 + 1),
            .suit = @fromBackingInt(@intCast(i / 13 % 4)),
            .id = @intCast(i),
        };
        game.shuffle();
        game.startBetting();
        return game;
    }

    fn shuffle(game: *Game) void {
        game.prng.random().shuffle(Card, &game.shoe);
        game.next_card = 0;
        game.running_count = 0;
        game.just_shuffled = true;
    }

    pub fn cardsLeft(game: *const Game) usize {
        return shoe_size - game.next_card;
    }

    pub fn decksLeft(game: *const Game) f32 {
        const halves = @round(@as(f32, @floatFromInt(game.cardsLeft())) / 26);
        return @max(halves, 1) / 2;
    }

    pub fn trueCount(game: *const Game) i32 {
        return @intFromFloat(@floor(@as(f32, @floatFromInt(game.running_count)) / game.decksLeft()));
    }

    pub fn unseenByValue(game: *const Game) [11]u32 {
        var counts: [11]u32 = @splat(0);
        for (game.shoe[game.next_card..]) |card| counts[card.value()] += 1;
        if (game.hole_hidden) counts[game.dealer.buffer[1].value()] += 1;
        return counts;
    }

    pub fn upcard(game: *const Game) Card {
        return game.dealer.buffer[0];
    }

    pub fn actingHand(game: *Game) *Hand {
        return &game.seats[game.turn_seat].hands[game.turn_hand];
    }

    pub fn actor(game: *const Game) ?usize {
        return switch (game.phase) {
            .betting, .insurance, .playing => game.turn_seat,
            .dealing, .dealer, .settled => null,
        };
    }

    fn draw(game: *Game) Card {
        const card = game.shoe[game.next_card];
        game.next_card += 1;
        return card;
    }

    fn drawVisible(game: *Game) Card {
        const card = game.draw();
        game.running_count += card.hiLo();
        return card;
    }

    fn nextSeat(game: *const Game, from: usize) ?usize {
        for (game.seats[from..], from..) |seat, i| {
            if (seat.control != .empty) return i;
        }
        return null;
    }

    pub fn startBetting(game: *Game) void {
        game.just_shuffled = game.round == 0;
        if (game.cardsLeft() <= cut_card) game.shuffle();
        game.round += 1;
        game.dealer = .{};
        game.hole_hidden = false;
        for (&game.seats) |*seat| {
            seat.hand_count = 0;
            seat.insurance = 0;
            seat.net = 0;
            if (seat.chips < min_bet) seat.chips = start_chips;
        }
        game.phase = .betting;
        game.turn_seat = game.nextSeat(0).?;
    }

    pub fn clampBet(game: *const Game, seat: usize, amount: i32) i32 {
        const most = @min(max_bet, @divFloor(game.seats[seat].chips, min_bet) * min_bet);
        return std.math.clamp(@divFloor(amount, min_bet) * min_bet, min_bet, most);
    }

    pub fn bet(game: *Game, amount: i32) void {
        const seat = &game.seats[game.turn_seat];
        const stake = game.clampBet(game.turn_seat, amount);
        seat.chips -= stake;
        seat.last_bet = stake;
        seat.hands[0] = .{ .bet = stake };
        seat.hand_count = 1;
        if (game.nextSeat(game.turn_seat + 1)) |next| {
            game.turn_seat = next;
        } else {
            game.phase = .dealing;
            game.deal_step = 0;
        }
    }

    pub fn advance(game: *Game) void {
        switch (game.phase) {
            .dealing => game.dealOne(),
            .dealer => game.dealerStep(),
            else => {},
        }
    }

    fn dealOne(game: *Game) void {
        while (game.deal_step < 2 * (max_seats + 1)) {
            const slot = game.deal_step % (max_seats + 1);
            const second = game.deal_step > max_seats;
            game.deal_step += 1;
            if (slot == max_seats) {
                game.dealer.add(if (second) game.draw() else game.drawVisible());
                game.hole_hidden = second;
                return;
            }
            const seat = &game.seats[slot];
            if (seat.control == .empty) continue;
            seat.hands[0].add(game.drawVisible());
            seat.hands[0].done = seat.hands[0].isBlackjack();
            return;
        }
        if (game.upcard().rank == 1) {
            game.phase = .insurance;
            game.turn_seat = 0;
            game.seekInsurance();
        } else {
            game.peek();
        }
    }

    fn seekInsurance(game: *Game) void {
        while (game.nextSeat(game.turn_seat)) |i| {
            game.turn_seat = i;
            if (game.seats[i].chips >= @divExact(game.seats[i].hands[0].bet, 2)) return;
            game.turn_seat += 1;
        }
        game.peek();
    }

    pub fn insure(game: *Game, accept: bool) void {
        const seat = &game.seats[game.turn_seat];
        if (accept) {
            seat.insurance = @divExact(seat.hands[0].bet, 2);
            seat.chips -= seat.insurance;
        }
        game.turn_seat += 1;
        game.seekInsurance();
    }

    fn peek(game: *Game) void {
        if (game.dealer.isBlackjack()) {
            game.phase = .dealer;
            return;
        }
        game.phase = .playing;
        game.turn_seat = 0;
        game.turn_hand = 0;
        game.seekTurn();
    }

    fn seekTurn(game: *Game) void {
        while (game.turn_seat < max_seats) {
            const seat = &game.seats[game.turn_seat];
            while (game.turn_hand < seat.hand_count) : (game.turn_hand += 1) {
                if (!seat.hands[game.turn_hand].done) return;
            }
            game.turn_seat += 1;
            game.turn_hand = 0;
        }
        game.phase = .dealer;
    }

    pub fn isLegal(game: *Game, move: Move) bool {
        if (game.phase != .playing) return false;
        const seat = &game.seats[game.turn_seat];
        const hand = game.actingHand();
        return switch (move) {
            .hit, .stand => true,
            .double => hand.len == 2 and seat.chips >= hand.bet,
            .split => hand.isPair() and seat.hand_count == 1 and seat.chips >= hand.bet,
            .surrender => hand.len == 2 and seat.hand_count == 1,
        };
    }

    pub fn play(game: *Game, move: Move) void {
        std.debug.assert(game.isLegal(move));
        const seat = &game.seats[game.turn_seat];
        const hand = game.actingHand();
        switch (move) {
            .hit => hand.add(game.drawVisible()),
            .stand => hand.done = true,
            .double => {
                seat.chips -= hand.bet;
                hand.bet *= 2;
                hand.doubled = true;
                hand.add(game.drawVisible());
                hand.done = true;
            },
            .split => {
                seat.chips -= hand.bet;
                const aces = hand.buffer[0].rank == 1;
                seat.hands[1] = .{ .bet = hand.bet, .from_split = true };
                seat.hands[1].add(hand.buffer[1]);
                hand.len = 1;
                hand.from_split = true;
                seat.hand_count = 2;
                for (seat.activeHands()) |*half| {
                    half.add(game.drawVisible());
                    half.done = aces or half.total() == 21;
                }
            },
            .surrender => {
                hand.surrendered = true;
                hand.done = true;
            },
        }
        if (hand.total() >= 21) hand.done = true;
        game.seekTurn();
    }

    fn anyoneLive(game: *Game) bool {
        for (&game.seats) |*seat| {
            for (seat.activeHands()) |*hand| if (hand.isLive()) return true;
        }
        return false;
    }

    fn dealerStep(game: *Game) void {
        if (game.hole_hidden) {
            game.hole_hidden = false;
            game.running_count += game.dealer.buffer[1].hiLo();
            return;
        }
        if (game.anyoneLive() and game.dealer.total() < 17) {
            game.dealer.add(game.drawVisible());
        } else {
            game.settle();
        }
    }

    fn settle(game: *Game) void {
        for (&game.seats) |*seat| {
            var staked = seat.insurance;
            var paid: i32 = if (game.dealer.isBlackjack()) seat.insurance * 3 else 0;
            for (seat.activeHands()) |*hand| {
                const outcome = judge(hand, &game.dealer);
                hand.outcome = outcome;
                staked += hand.bet;
                paid += switch (outcome) {
                    .win => hand.bet * 2,
                    .lose => 0,
                    .push => hand.bet,
                    .blackjack => @divExact(hand.bet * 5, 2),
                    .surrender => @divExact(hand.bet, 2),
                };
            }
            seat.chips += paid;
            seat.net = paid - staked;
        }
        game.phase = .settled;
    }
};

fn judge(hand: *const Hand, dealer: *const Hand) Outcome {
    if (hand.surrendered) return .surrender;
    if (hand.isBust()) return .lose;
    if (hand.isBlackjack()) return if (dealer.isBlackjack()) .push else .blackjack;
    if (dealer.isBlackjack()) return .lose;
    if (dealer.isBust() or hand.total() > dealer.total()) return .win;
    return if (hand.total() == dealer.total()) .push else .lose;
}

const testing = std.testing;

pub fn testHand(ranks: []const u8) Hand {
    var hand: Hand = .{};
    for (ranks) |rank| hand.add(.{ .rank = rank, .suit = .spades, .id = 0 });
    return hand;
}

pub fn testGame(ranks: []const u8) Game {
    var game: Game = .init(1, .{ .human, .empty, .empty, .empty, .empty });
    for (ranks, 0..) |rank, i| game.shoe[i].rank = rank;
    game.bet(100);
    while (game.phase == .dealing) game.advance();
    return game;
}

fn finish(game: *Game) void {
    while (game.phase == .dealer) game.advance();
}

test "hand totals" {
    try testing.expectEqual(21, testHand(&.{ 1, 13 }).total());
    try testing.expect(testHand(&.{ 1, 13 }).isBlackjack());
    try testing.expectEqual(12, testHand(&.{ 1, 1 }).total());
    try testing.expect(testHand(&.{ 1, 6 }).isSoft());
    try testing.expect(!testHand(&.{ 1, 6, 10 }).isSoft());
    try testing.expectEqual(17, testHand(&.{ 1, 6, 10 }).total());
    try testing.expect(testHand(&.{ 10, 6, 6 }).isBust());
}

test "blackjack pays 3 to 2" {
    var game = testGame(&.{ 1, 9, 13, 8 });
    finish(&game);
    try testing.expectEqual(Outcome.blackjack, game.seats[0].hands[0].outcome.?);
    try testing.expectEqual(1150, game.seats[0].chips);
}

test "double win pays twice the stake" {
    var game = testGame(&.{ 5, 6, 6, 10, 10, 10 });
    game.play(.double);
    finish(&game);
    try testing.expectEqual(1200, game.seats[0].chips);
    try testing.expectEqual(200, game.seats[0].net);
}

test "split plays two hands" {
    var game = testGame(&.{ 8, 6, 8, 10, 3, 10, 10, 10 });
    game.play(.split);
    try testing.expectEqual(2, game.seats[0].hand_count);
    try testing.expect(!game.isLegal(.surrender));
    try testing.expect(!game.isLegal(.split));
    game.play(.hit);
    game.play(.stand);
    finish(&game);
    try testing.expectEqual(200, game.seats[0].net);
    try testing.expectEqual(1200, game.seats[0].chips);
}

test "split aces get one card each and never count as blackjack" {
    var game = testGame(&.{ 1, 6, 1, 10, 3, 13, 10 });
    game.play(.split);
    try testing.expectEqual(Phase.dealer, game.phase);
    finish(&game);
    try testing.expectEqual(Outcome.win, game.seats[0].hands[1].outcome.?);
    try testing.expectEqual(1200, game.seats[0].chips);
}

test "the count ignores the hole card until it is shown, and restarts after a shuffle" {
    var game = testGame(&.{ 10, 9, 8, 10 });
    try testing.expectEqual(-1, game.running_count);
    game.play(.stand);
    try testing.expectEqual(-1, game.running_count);
    game.advance();
    try testing.expectEqual(-2, game.running_count);
    finish(&game);
    game.startBetting();
    try testing.expectEqual(-2, game.running_count);
    try testing.expect(!game.just_shuffled);
    game.next_card = shoe_size - cut_card;
    game.startBetting();
    try testing.expectEqual(0, game.running_count);
    try testing.expect(game.just_shuffled);
    try testing.expectEqual(shoe_size, game.cardsLeft());
}

test "insurance covers a dealer blackjack" {
    var game = testGame(&.{ 10, 1, 9, 13 });
    try testing.expectEqual(Phase.insurance, game.phase);
    game.insure(true);
    finish(&game);
    try testing.expectEqual(1000, game.seats[0].chips);
}

test "surrender returns half and the dealer does not draw" {
    var game = testGame(&.{ 10, 10, 6, 6 });
    game.play(.surrender);
    finish(&game);
    try testing.expectEqual(950, game.seats[0].chips);
    try testing.expectEqual(2, game.dealer.len);
}

test "random play keeps chips and the count consistent" {
    var game: Game = .init(7, .{ .human, .ai, .empty, .human, .ai });
    const random = game.prng.random();
    for (0..2000) |_| {
        var before: [max_seats]i32 = undefined;
        for (game.seats, &before) |seat, *chips| chips.* = seat.chips;
        while (game.phase != .settled) switch (game.phase) {
            .betting => game.bet(random.intRangeAtMost(i32, 0, 700)),
            .insurance => game.insure(random.boolean()),
            .playing => {
                const move = random.enumValue(Move);
                if (game.isLegal(move)) game.play(move);
            },
            else => game.advance(),
        };
        var count: i32 = 0;
        for (game.shoe[0..game.next_card]) |card| count += card.hiLo();
        try testing.expectEqual(count, game.running_count);
        for (game.seats, before) |seat, chips| {
            try testing.expect(seat.chips >= 0);
            try testing.expectEqual(chips + seat.net, seat.chips);
        }
        game.startBetting();
    }
}
