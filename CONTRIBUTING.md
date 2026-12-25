# Contributing

Bug reports, ideas and code are welcome. For anything bigger than a fix, please open an issue first.

## Building

You need a Mac with Apple silicon, macOS 14 or later, and Xcode or the Command Line Tools (`xcode-select --install`). The app is developed with Swift 6.3.

```bash
scripts/build-app.sh debug
open build/debug/Foolscap.app
```

Debug builds have their own settings and library, separate from your real files.

[Architecture](docs/ARCHITECTURE.md) describes the code.

## Testing

| Command | Purpose |
| --- | --- |
| `scripts/test.sh [suites]` | Engine tests, about 30 seconds |
| `scripts/ui-check.sh <folder> [parts]` | UI tests, a few minutes. Don't use the Mac meanwhile. Reports and screenshots go to the folder |
| `scripts/profile.sh <folder> [speed\|lag\|erase\|paper]` | Timings. Run before and after changes to writing, erasing or drawing |

Run the first two before a pull request. GitHub can't run the UI tests, or the engine tests that need a GPU.

## Rules

- Never risk losing a drawing. Don't overwrite a file before its replacement is complete, delete only to the Trash, and report every error.
- Keep work off the main thread while the pen is down.
- Old files must open unchanged, and exported clips must stay the same unless the change is about that.
- A fix comes with a test that fails without it.
- No dependencies.
- Comments explain why. Match the code around you; lines can be up to about 170 characters.

## Releasing

1. Raise both versions in `scripts/Info.plist` and update `CHANGELOG.md`.
2. Run the tests, then `scripts/build-app.sh`.

The build isn't notarised. An app that opens on other Macs without a warning has to be signed and notarised with an Apple Developer account.

## License

Contributions are published under the [GPL, version 3 or later](LICENSE).
