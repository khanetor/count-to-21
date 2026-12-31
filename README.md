# Count to 21

A cartoon blackjack game that teaches you to count cards.

![The coach explains a move](docs/guide.png)

You play against AI players and a penguin dealer. An owl coach shows the count on every card, tells you the best move, and explains why.

## Download

Get the latest build for macOS (Apple silicon), Windows (x64) or Linux (x64) from [Releases](https://github.com/khanetor/count-to-21/releases).

The builds are not signed by Apple or Microsoft:

- macOS: if macOS blocks the app, open System Settings > Privacy & Security and choose Open Anyway.
- Windows: if SmartScreen appears, choose More info > Run anyway.

## Play

Choose who sits in each of the five seats: a player, an AI, or nobody. Several people can play on one computer.

| Move | Key | What it does |
|---|---|---|
| Hit | H | Take a card |
| Stand | S | Keep your hand |
| Double | D | Double the bet and take exactly one card |
| Split | P | Turn a pair into two hands |
| Fold | F | Give up and get half of the bet back (casinos call this surrender) |

Enter presses the glowing button.

The button in the bottom right corner switches to full screen, and so does F11. Escape goes back to the window. The game remembers your choice.

Rules: six decks, reshuffled when a quarter is left. The dealer stands on all 17s. Blackjack pays 3 to 2. You can split once, and double after a split.

## Learn to count

1. Read **How to count** on the title screen. It takes two minutes.
2. Play with the coach on **Guide**. You see the count, the best move and the reason.
3. Switch the coach to **Quiz** in the settings. The count is hidden, and the coach asks you for it after each round.

![Quiz mode](docs/quiz.png)

The game teaches the Hi-Lo count, basic strategy for six decks, and the best known moves that depend on the count.

## AI players

AI players use a System One (decision) model. By default the game looks for [Ollama](https://ollama.com) on your computer:

```sh
ollama pull d3:4b
```

`d3:4b` played best in our test of three small models: it chose the book move in 74% of hands.

To use another server, open the settings, enter its address and token, and press **Find models**. The list shows what the server really offers. It works with Ollama and with servers that offer `/v1/systemone`, such as TypeSafe and OpenRouter (`https://openrouter.ai/api`).

Without a server, AI players follow the strategy book, so the game also works offline.

The settings, including the token, are stored as plain text in your user folder. On macOS and Linux only your user can read the file.

## Build

You need [Zig](https://ziglang.org) 0.17.1.

```sh
zig build run
zig build test
```

On Linux, install the X11 headers first. The package list is in [build.yml](.github/workflows/build.yml).

To publish a release, push a tag such as `v1.0.0`.

## Credits

Made with [raylib](https://www.raylib.com) and [raylib-zig](https://github.com/raylib-zig/raylib-zig). Fonts: Lilita One and Nunito, both under the SIL Open Font License. The game is under the [GPL-3.0](LICENSE).
