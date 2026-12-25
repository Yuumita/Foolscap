# Contributing

Thank you for helping. Bug reports and ideas are as welcome as code. For anything larger than a fix, open an issue first, so that
nobody writes something that then doesn't fit.

## Getting started

You need a Mac with Apple silicon, macOS 14 or later, and Xcode or just its Command Line Tools (`xcode-select --install`).
The app is developed with Swift 6.3.

```bash
scripts/build-app.sh debug
open build/debug/Foolscap.app
```

A debug build has its own settings and its own library, so you can't damage your real files with it.

[How it works inside](docs/ARCHITECTURE.md) is the best place to start reading.

## Before a pull request

| Command | What it does |
| --- | --- |
| `scripts/test.sh [suites]` | Engine tests, about half a minute |
| `scripts/ui-check.sh <folder> [parts]` | The app tests itself with pen input and clicks, and leaves screenshots and reports in the folder. A few minutes. Best not to use the Mac meanwhile |
| `scripts/profile.sh <folder> [speed\|lag\|erase\|paper]` | Timings. Run it before and after anything that touches writing, erasing or drawing |

GitHub builds the app and runs the engine tests, except those that draw or export video: its Macs have no graphics processor for that.
It can't run the window checks either. So please run both yourself.

## What matters here

1. **Nobody loses a drawing.** Never write over a file before its replacement is complete, delete only by moving to the Trash, and never fail in silence.
2. **Writing feels instant.** Nothing may happen on the main thread between two samples of the pen that can happen later.
3. **Old files open unchanged**, and exported clips stay the same unless that is the point of the change.
4. **Few features, all finished.** A button that does nothing is worse than no button.

## Style

- Plain words in the interface: short, and what happens rather than how.
- Comments say why. Names say what.
- No dependencies.
- Match the code around you. Lines go up to about 170 characters.
- A fix comes with a test that fails without it.

## Making a release

1. Raise both versions in `scripts/Info.plist` and complete `CHANGELOG.md`.
2. Run all of the above, then `scripts/build-app.sh`.
3. The result is signed only for the Mac it was built on. To hand out a finished app that opens elsewhere without a warning, it
   has to be signed and notarised with an Apple Developer account.

By contributing you agree that your work is published under the [GNU General Public License](LICENSE), version 3 or later.
