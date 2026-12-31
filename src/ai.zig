const std = @import("std");
const rules = @import("count_to_21").game;
const strategy = @import("count_to_21").strategy;

const Io = std.Io;
const Allocator = std.mem.Allocator;

pub const max_models = 256;
const max_name = 160;
const timeout_seconds = 20;
const max_list_bytes = 16 * 1024 * 1024;
const max_answer_bytes = 64 * 1024;
const bet_unit = 20;

pub const Server = struct { url: []const u8, token: []const u8 };

pub const Failure = error{ Unreachable, Rejected, BadReply, NoModels, Timeout };

pub const Models = struct {
    buffers: [max_models][max_name]u8 = undefined,
    lengths: [max_models]usize = @splat(0),
    count: usize = 0,

    pub fn get(models: *const Models, index: usize) []const u8 {
        return models.buffers[index][0..models.lengths[index]];
    }

    pub fn contains(models: *const Models, name: []const u8) bool {
        for (0..models.count) |i| if (std.mem.eql(u8, models.get(i), name)) return true;
        return false;
    }

    fn add(models: *Models, name: []const u8) void {
        if (models.count == max_models or name.len > max_name) return;
        @memcpy(models.buffers[models.count][0..name.len], name);
        models.lengths[models.count] = name.len;
        models.count += 1;
    }
};

const Option = struct { key: []const u8, meaning: []const u8 };
const Answer = struct { choice: usize, probability: f32 };

fn Task(comptime Result: type) type {
    return struct {
        const Self = @This();

        arena: std.heap.ArenaAllocator,
        future: ?Io.Future(void) = null,
        done: std.atomic.Value(bool) = .init(false),
        started: Io.Timestamp = undefined,
        result: Failure!Result = error.Unreachable,

        fn start(task: *Self, io: Io, comptime work: anytype, args: anytype) void {
            task.done.store(false, .monotonic);
            task.started = .now(io, .awake);
            const Runner = struct {
                fn run(self: *Self, arguments: @TypeOf(args)) void {
                    self.result = @call(.auto, work, arguments);
                    self.done.store(true, .release);
                }
            };
            task.future = io.concurrent(Runner.run, .{ task, args }) catch null;
        }

        fn poll(task: *Self, io: Io) ?(Failure!Result) {
            if (task.future == null) return error.Unreachable;
            if (task.done.load(.acquire)) {
                task.cancel(io);
                return task.result;
            }
            if (task.started.untilNow(io, .awake).toSeconds() < timeout_seconds) return null;
            task.cancel(io);
            return error.Timeout;
        }

        fn cancel(task: *Self, io: Io) void {
            if (task.future) |*future| future.cancel(io);
            task.future = null;
            _ = task.arena.reset(.free_all);
        }
    };
}

pub const Decision = struct {
    action: union(enum) { bet: i32, insure: bool, move: rules.Move },
    confidence: ?f32,
};

pub const Ai = struct {
    io: Io,
    http: std.http.Client,
    search: Task(Models),
    question: Task(Answer),
    option_buffer: [std.enums.values(rules.Move).len]Option = undefined,
    options: []const Option = &.{},
    searching: bool = false,
    models: Models = .{},
    search_failure: ?Failure = null,
    online: bool = false,
    failed_round: usize = 0,
    paused: bool = false,

    pub fn init(io: Io, gpa: Allocator) Ai {
        return .{
            .io = io,
            .http = .{ .allocator = gpa, .io = io },
            .search = .{ .arena = .init(gpa) },
            .question = .{ .arena = .init(gpa) },
        };
    }

    pub fn deinit(ai: *Ai) void {
        ai.search.cancel(ai.io);
        ai.question.cancel(ai.io);
        ai.search.arena.deinit();
        ai.question.arena.deinit();
        ai.http.deinit();
    }

    pub fn findModels(ai: *Ai, server: Server) void {
        ai.search.cancel(ai.io);
        ai.searching = true;
        ai.search_failure = null;
        ai.models.count = 0;
        const arena = ai.search.arena.allocator();
        const copy = copyServer(arena, server) catch return;
        ai.search.start(ai.io, searchModels, .{ &ai.http, arena, copy });
    }

    pub fn forgetModels(ai: *Ai) void {
        ai.search.cancel(ai.io);
        ai.question.cancel(ai.io);
        ai.searching = false;
        ai.search_failure = null;
        ai.models.count = 0;
        ai.online = false;
    }

    pub fn update(ai: *Ai) void {
        if (!ai.searching) return;
        const result = ai.search.poll(ai.io) orelse return;
        ai.searching = false;
        if (result) |models| {
            ai.models = models;
        } else |failure| {
            ai.search_failure = failure;
        }
    }

    pub fn ask(ai: *Ai, game: *rules.Game, server: Server, model: []const u8) void {
        ai.question.cancel(ai.io);
        if (model.len == 0 or ai.paused or game.round == ai.failed_round) return;
        const arena = ai.question.arena.allocator();
        const body = ai.writeQuestion(arena, game, model) catch return;
        const copy = copyServer(arena, server) catch return;
        ai.question.start(ai.io, askQuestion, .{ &ai.http, arena, copy, body, ai.options });
    }

    pub fn restart(ai: *Ai) void {
        ai.question.cancel(ai.io);
        ai.failed_round = 0;
        ai.paused = false;
    }

    pub fn decide(ai: *Ai, game: *rules.Game) ?Decision {
        const result = ai.question.poll(ai.io) orelse return null;
        const answer = result catch |failure| {
            ai.online = false;
            if (failure == error.Timeout) ai.paused = true;
            ai.failed_round = game.round;
            return bookDecision(game);
        };
        ai.online = true;
        const key = ai.options[answer.choice].key;
        return .{
            .confidence = answer.probability,
            .action = switch (game.phase) {
                .betting => .{ .bet = bet_unit * bet_sizes[answer.choice] },
                .insurance => .{ .insure = answer.choice == 0 },
                else => .{ .move = std.meta.stringToEnum(rules.Move, key).? },
            },
        };
    }

    fn writeQuestion(ai: *Ai, arena: Allocator, game: *rules.Game, model: []const u8) ![]const u8 {
        var out: Io.Writer.Allocating = .init(arena);
        var json: std.json.Stringify = .{ .writer = &out.writer };
        try json.beginObject();
        try json.objectField("model");
        try json.write(model);
        try json.objectField("state");
        const instructions = switch (game.phase) {
            .betting => blk: {
                ai.options = &bet_options;
                try json.write(.{ .running_count = game.running_count, .true_count = game.trueCount() });
                break :blk "How big should the next blackjack bet be for this card count?";
            },
            .insurance => blk: {
                ai.options = &insurance_options;
                try json.write(.{ .true_count = game.trueCount(), .insurance_pays_when_true_count_is_at_least = strategy.insurance_at });
                break :blk "Should the player take insurance?";
            },
            else => blk: {
                ai.options = moveOptions(&ai.option_buffer, game);
                try writeHand(&json, arena, game);
                break :blk "Which blackjack move follows basic strategy for this hand?";
            },
        };
        try json.objectField("questions");
        try json.beginObject();
        try json.objectField("answer");
        try json.beginObject();
        try json.objectField("type");
        try json.write("choice");
        try json.objectField("instructions");
        try json.write(instructions);
        try json.objectField("criteria");
        try json.beginObject();
        for (ai.options) |option| {
            try json.objectField(option.key);
            try json.write(option.meaning);
        }
        try json.endObject();
        try json.endObject();
        try json.endObject();
        try json.endObject();
        return out.written();
    }
};

const bet_sizes = [_]i32{ 1, 3, 6 };
const bet_options = [_]Option{
    .{ .key = "small", .meaning = "True count is 1 or less, the house has the edge" },
    .{ .key = "medium", .meaning = "True count is 2 or 3, the player has a small edge" },
    .{ .key = "large", .meaning = "True count is 4 or more, the player has a big edge" },
};
const insurance_options = [_]Option{
    .{ .key = "yes", .meaning = "True count is 3 or more" },
    .{ .key = "no", .meaning = "True count is less than 3" },
};

fn moveOptions(buffer: []Option, game: *rules.Game) []const Option {
    var count: usize = 0;
    for (std.enums.values(rules.Move)) |move| {
        if (!game.isLegal(move)) continue;
        buffer[count] = .{ .key = @tagName(move), .meaning = switch (move) {
            .hit => "Total is low, or the dealer is strong and the total is below 17",
            .stand => "Total is 17 or more, or the dealer is weak and hitting could bust",
            .double => "Total is 9, 10 or 11 and the dealer is weaker",
            .split => "A pair of aces or eights, or a small pair against a weak dealer",
            .surrender => "Total is 15 or 16 against a dealer 9, 10 or ace",
        } };
        count += 1;
    }
    return buffer[0..count];
}

fn writeHand(json: *std.json.Stringify, arena: Allocator, game: *rules.Game) !void {
    const dealer_bust_percent = [_]u32{ 0, 12, 35, 37, 40, 42, 42, 26, 24, 23, 21 };
    const hand = game.actingHand();
    const up = game.upcard().value();
    var cards: std.ArrayList([]const u8) = .empty;
    for (hand.cards()) |card| try cards.append(arena, try cardName(arena, card.value()));
    const softness = if (hand.isSoft()) "soft" else "hard";
    try json.write(.{
        .hand = try std.fmt.allocPrint(arena, "{s} {d}", .{ softness, hand.total() }),
        .cards = cards.items,
        .dealer_upcard = try cardName(arena, up),
        .chance_to_bust_if_hit = try std.fmt.allocPrint(arena, "{d}%", .{strategy.bustPercent(game, hand)}),
        .chance_dealer_busts = try std.fmt.allocPrint(arena, "{d}%", .{dealer_bust_percent[up]}),
        .dealer_strength = if (up >= 2 and up <= 6) "weak" else "strong",
    });
}

fn cardName(arena: Allocator, value: u8) ![]const u8 {
    return if (value == 1) "A" else std.fmt.allocPrint(arena, "{d}", .{value});
}

fn bookDecision(game: *rules.Game) Decision {
    return .{ .confidence = null, .action = switch (game.phase) {
        .betting => .{ .bet = bet_unit * strategy.betUnits(game.trueCount()) },
        .insurance => .{ .insure = strategy.wantsInsurance(game) },
        else => .{ .move = strategy.advise(game).move },
    } };
}

fn copyServer(arena: Allocator, server: Server) !Server {
    const trimmed = std.mem.trimEnd(u8, server.url, "/ ");
    const root = std.mem.cutSuffix(u8, trimmed, "/v1") orelse trimmed;
    return .{ .url = try arena.dupe(u8, root), .token = try arena.dupe(u8, server.token) };
}

fn host(uri: std.Uri) []const u8 {
    const component = uri.host orelse return "";
    return switch (component) {
        inline else => |text| text,
    };
}

pub fn sameOrigin(a: []const u8, b: []const u8) bool {
    if (std.mem.eql(u8, a, b)) return true;
    const first = std.Uri.parse(a) catch return false;
    const second = std.Uri.parse(b) catch return false;
    return std.ascii.eqlIgnoreCase(first.scheme, second.scheme) and
        std.ascii.eqlIgnoreCase(host(first), host(second)) and first.port == second.port;
}

pub fn sendsTokenInClear(url: []const u8) bool {
    const uri = std.Uri.parse(url) catch return false;
    if (!std.ascii.eqlIgnoreCase(uri.scheme, "http")) return false;
    for ([_][]const u8{ "localhost", "127.0.0.1", "[::1]" }) |local| {
        if (std.ascii.eqlIgnoreCase(host(uri), local)) return false;
    }
    return true;
}

const Reply = struct { status: std.http.Status, body: []const u8 };

fn send(http: *std.http.Client, arena: Allocator, server: Server, path: []const u8, payload: ?[]const u8, max_bytes: usize) !Reply {
    var body: Io.Writer = .fixed(try arena.alloc(u8, max_bytes));
    const bearer = try std.fmt.allocPrint(arena, "Bearer {s}", .{server.token});
    const result = try http.fetch(.{
        .location = .{ .url = try std.mem.concat(arena, u8, &.{ server.url, path }) },
        .payload = payload,
        .response_writer = &body,
        .redirect_behavior = .unhandled,
        .headers = .{
            .content_type = if (payload == null) .default else .{ .override = "application/json" },
            .authorization = if (server.token.len == 0) .default else .{ .override = bearer },
        },
    });
    return .{ .status = result.status, .body = body.buffered() };
}

fn searchModels(http: *std.http.Client, arena: Allocator, server: Server) Failure!Models {
    const ollama = send(http, arena, server, "/api/tags", null, max_list_bytes) catch return error.Unreachable;
    if (ollama.status == .ok) {
        if (parseOllamaModels(arena, ollama.body)) |models| {
            return if (models.count == 0) error.NoModels else models;
        } else |_| {}
    }
    const listed = send(http, arena, server, "/v1/models?output_modalities=all", null, max_list_bytes) catch return error.Unreachable;
    switch (listed.status) {
        .ok => {},
        .unauthorized, .forbidden => return error.Rejected,
        else => return error.BadReply,
    }
    const parsed = parseModelList(arena, listed.body) catch return error.BadReply;
    var models: Models = .{};
    for (0..parsed.models.count) |i| {
        const name = parsed.models.get(i);
        if (!parsed.unverified[i] or answersQuestions(http, arena, server, name)) models.add(name);
    }
    return if (models.count == 0) error.NoModels else models;
}

fn parseOllamaModels(arena: Allocator, body: []const u8) !Models {
    const Listing = struct { models: []const struct { name: []const u8, capabilities: []const []const u8 = &.{} } };
    const listing = try std.json.parseFromSliceLeaky(Listing, arena, body, .{ .ignore_unknown_fields = true });
    var models: Models = .{};
    for (listing.models) |model| if (includes(model.capabilities, "decision")) models.add(model.name);
    return models;
}

const ModelList = struct { models: Models = .{}, unverified: [max_models]bool = @splat(false) };

fn parseModelList(arena: Allocator, body: []const u8) !ModelList {
    const Architecture = struct { output_modalities: ?[]const []const u8 = null };
    const Listing = struct { data: []const struct { id: []const u8, architecture: ?Architecture = null } };
    const listing = try std.json.parseFromSliceLeaky(Listing, arena, body, .{ .ignore_unknown_fields = true });
    var list: ModelList = .{};
    for (listing.data) |model| {
        const modalities = if (model.architecture) |architecture| architecture.output_modalities else null;
        if (modalities) |known| if (!includes(known, "decisions")) continue;
        const index = list.models.count;
        list.models.add(model.id);
        if (list.models.count > index) list.unverified[index] = modalities == null;
    }
    return list;
}

fn answersQuestions(http: *std.http.Client, arena: Allocator, server: Server, model: []const u8) bool {
    const options = [_]Option{ .{ .key = "yes", .meaning = "The light is on" }, .{ .key = "no", .meaning = "The light is off" } };
    const body = std.json.Stringify.valueAlloc(arena, .{
        .model = model,
        .state = "The light is on.",
        .questions = .{ .answer = .{
            .type = "choice",
            .instructions = "Is the light on?",
            .criteria = .{ .yes = options[0].meaning, .no = options[1].meaning },
        } },
    }, .{}) catch return false;
    _ = askQuestion(http, arena, server, body, &options) catch return false;
    return true;
}

fn includes(list: []const []const u8, wanted: []const u8) bool {
    for (list) |item| if (std.mem.eql(u8, item, wanted)) return true;
    return false;
}

fn askQuestion(http: *std.http.Client, arena: Allocator, server: Server, body: []const u8, options: []const Option) Failure!Answer {
    const reply = send(http, arena, server, "/v1/systemone", body, max_answer_bytes) catch return error.Unreachable;
    if (reply.status != .ok) return error.BadReply;
    return parseAnswer(arena, reply.body, options) catch error.BadReply;
}

fn parseAnswer(arena: Allocator, body: []const u8, options: []const Option) !Answer {
    const Response = struct {
        answers: struct {
            answer: struct { choice: []const u8, probabilities: std.json.ArrayHashMap(f32) },
        },
    };
    const response = try std.json.parseFromSliceLeaky(Response, arena, body, .{ .ignore_unknown_fields = true });
    const answer = response.answers.answer;
    for (options, 0..) |option, i| {
        if (!std.mem.eql(u8, option.key, answer.choice)) continue;
        return .{ .choice = i, .probability = answer.probabilities.map.get(option.key) orelse return error.MissingProbability };
    }
    return error.UnknownChoice;
}

const testing = std.testing;

test "model discovery keeps only System One models" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const ollama = try parseOllamaModels(arena.allocator(),
        \\{"models":[{"name":"chat:1b","size":1,"capabilities":["completion"]},{"name":"d3:4b","capabilities":["decision","vision"]},{"name":"old"}]}
    );
    try testing.expectEqual(1, ollama.count);
    try testing.expectEqualStrings("d3:4b", ollama.get(0));

    const listed = try parseModelList(arena.allocator(),
        \\{"data":[{"id":"a/chat","architecture":{"output_modalities":["text"]}},{"id":"b/jev","architecture":{"output_modalities":["decisions"]}},{"id":"mystery"}]}
    );
    try testing.expectEqual(2, listed.models.count);
    try testing.expectEqualStrings("b/jev", listed.models.get(0));
    try testing.expect(!listed.unverified[0]);
    try testing.expectEqualStrings("mystery", listed.models.get(1));
    try testing.expect(listed.unverified[1]);
}

test "answers map to options and bad answers fail" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const good = try parseAnswer(arena.allocator(),
        \\{"model":"d3","answers":{"answer":{"type":"choice","choice":"no","probabilities":{"yes":0.2,"no":0.8},"confidence":0.3}},"usage":{}}
    , &insurance_options);
    try testing.expectEqual(1, good.choice);
    try testing.expectApproxEqAbs(0.8, good.probability, 0.001);
    try testing.expectError(error.UnknownChoice, parseAnswer(arena.allocator(),
        \\{"answers":{"answer":{"choice":"maybe","probabilities":{"maybe":1}}}}
    , &insurance_options));
}

test "a new server origin is detected" {
    try testing.expect(sameOrigin("http://localhost:11434", "http://localhost:11434/v1/"));
    try testing.expect(!sameOrigin("https://openrouter.ai/api", "https://api.typesafe.ai"));
    try testing.expect(!sameOrigin("https://openrouter.ai/api", "http://openrouter.ai/api"));
    try testing.expect(!sameOrigin("http://localhost:1", "http://localhost:2"));
    try testing.expect(sendsTokenInClear("http://10.0.0.5:11434"));
    try testing.expect(!sendsTokenInClear("http://127.0.0.1:11434"));
    try testing.expect(!sendsTokenInClear("https://openrouter.ai/api"));
}

test "server address accepts a trailing slash and v1" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_][]const u8{ "http://host:1", "http://host:1/", "http://host:1/v1", "http://host:1/v1/" }) |url| {
        const server = try copyServer(arena.allocator(), .{ .url = url, .token = "" });
        try testing.expectEqualStrings("http://host:1", server.url);
    }
}
