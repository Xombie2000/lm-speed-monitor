# LM Speed Monitor

[![CI](https://github.com/Xombie2000/lm-speed-monitor/actions/workflows/ci.yml/badge.svg)](https://github.com/Xombie2000/lm-speed-monitor/actions/workflows/ci.yml)

LM Speed Monitor is a lightweight native macOS app that displays the real inference speed reported by LM Studio and Bionic. It runs the supported `lms` log stream in the background, reads `tokensPerSecond` statistics, and never estimates performance from CPU or GPU utilization. When `lms log stream` does not emit stats (e.g. Bionic 1.2.x), the app falls back to parsing the Bionic server log files.

The app provides a compact SwiftUI window, a menu-bar readout, an optional always-on-top floating window, recent history, and a one-click Markdown report for comparing models in ChatGPT.

![LM Speed Monitor showing live LM Studio inference statistics](docs/images/lm-speed-monitor.png)

> [!NOTE]
> This is an independent community project. It is not affiliated with, endorsed by, or maintained by LM Studio.

## Features

- Actual LM Studio `tokensPerSecond`, prompt tokens, generated tokens, total tokens, and time to first token
- Rolling average over the latest 10 generations
- Recent-speed history graph
- Menu-bar status such as `⚡ 105 t/s` and an explicit Idle state
- Compact floating window with optional Always on Top
- ChatGPT-ready Markdown comparison reports copied to the clipboard
- Safe CLI discovery through common install locations, the app environment, and the user's login-shell `PATH`
- Automatic reconnect with capped exponential backoff
- Local persistence of recent statistics and no telemetry
- Native Apple Silicon Swift/SwiftUI implementation with no third-party runtime dependencies

## Requirements

- Apple Silicon Mac
- macOS 15 or later
- LM Studio or Bionic with the `lms` CLI installed
- Apple Command Line Tools or Xcode when building from source

LM Speed Monitor checks locations including:

- `~/.lmstudio/bin/lms`
- `/Applications/Bionic.app/Contents/Resources/app/.webpack-bionic/lms`
- `/Applications/Bionic.app/Contents/MacOS/lms`
- `/Applications/LM Studio.app/Contents/Resources/app/.webpack-bionic/lms`
- `/opt/homebrew/bin/lms`
- `/usr/local/bin/lms`
- The inherited and login-shell `PATH`

## Installation

### Build from source

No Homebrew packages or third-party dependencies are required.

```sh
git clone https://github.com/Xombie2000/lm-speed-monitor.git
cd lm-speed-monitor
zsh ./scripts/test.sh
zsh ./build.sh
ditto ".build/LM Speed Monitor.app" "/Applications/LM Speed Monitor.app"
open "/Applications/LM Speed Monitor.app"
```

The finished app is created at `.build/LM Speed Monitor.app` and is ad-hoc signed for local use.

### Downloadable releases

Official Developer ID-signed and notarized binaries are not available yet. GitHub-generated or locally built ad-hoc binaries can trigger Gatekeeper when transferred to another Mac. See [Release process](docs/RELEASING.md) for the steps required to distribute a notarized build.

## Usage

Launch **LM Speed Monitor** normally from Applications, then use Bionic or LM Studio as usual. Statistics update as soon as LM Studio emits the completed generation record.

The copy icon creates a standalone Markdown benchmark containing:

- Model name
- Exact latest and rolling-average token speed
- Prompt, generated, and total token counts
- TTFT
- Measurement provenance
- A table of the latest 10 generations

The trash icon clears saved history after a native confirmation prompt.

## How monitoring works

The app launches this read-only child process with newline-delimited JSON enabled:

```sh
lms log stream --source model --filter output --stats --json
```

JSON fields are found recursively and without relying on field order. A text parser remains as a fallback for older CLI output. When `lms log stream` produces no output (e.g. Bionic 1.2.x), the app falls back to reading the Bionic server log files from `~/.lmstudio/apps/bionic/server-logs/`.

Model discovery uses generation metadata first and periodically checks `lms ps --json` without aggressive polling.

Token speed is event-driven rather than periodically sampled. LM Studio generally reports `tokensPerSecond` when a generation completes, so the value does not change token-by-token during generation.

## Privacy and resource use

- No analytics or telemetry
- No cloud services
- No model prompts or generated text are persisted by the app
- Statistics are stored locally in macOS `UserDefaults`
- No network requests are made by LM Speed Monitor; communication is performed through the local `lms` process
- Idle UI state uses no periodic refresh timer

The `lms` child is terminated synchronously when the app quits, preventing orphan monitoring processes.

## Development

Run the core test suite:

```sh
zsh ./scripts/test.sh
```

Build and verify the release app:

```sh
zsh ./build.sh
```

Run both:

```sh
make check
```

The test suite covers JSON and legacy-text parsing, aliases and nested model metadata, UI formatting, comparison-report accuracy, reconnect backoff, and CLI discovery priority.

## Project structure

```text
Sources/       Swift application and monitoring code
Tests/         Dependency-free core test runner
Tools/         Native app-icon generation helpers
Resources/     App metadata
scripts/       Repeatable development commands
docs/          Release documentation
```

## Troubleshooting

### `lms CLI not found`

Confirm LM Studio or Bionic has installed its CLI. The usual location is `~/.lmstudio/bin/lms`. The app retries discovery every 30 seconds.

### The last speed remains visible

This is intentional. When no generation is active, the most recent speed remains visible and the app displays Idle.

### No model name appears

Some LM Studio events do not contain model metadata. The app checks `lms ps --json` about once per minute and falls back to “LM Studio” when no name is available.

### The log stream exits

The app reconnects after 2, 4, 8, 15, and then 30 seconds. The delay resets after a stable connection.

## Contributing

Bug reports and pull requests are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) before submitting changes. Security-sensitive findings should follow [SECURITY.md](SECURITY.md).

## License

LM Speed Monitor is released under the [MIT License](LICENSE).
