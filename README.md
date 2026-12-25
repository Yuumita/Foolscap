<img src="docs/images/icon.png" width="96" alt="A jester's cap drawn in one stroke">

# Foolscap

**Paper for unfinished ideas.**

Foolscap is a sketchbook for your Mac and pen tablet. Draw, take notes, work through a problem or write on a PDF, on paper that never runs out. And when you want to show someone how you got there, your writing can draw itself again as a video.

![A sketch: writing on a PDF](docs/images/sketch.png)

## Sketch

- **Paper that suits you:** an endless canvas, an endless page, or A4, Letter and wide pages, with dots, lines or grids.
- **Fast.** Ink follows the pen without lag, also in very long sketches, and pressure works with any tablet.
- **Pictures and PDFs** to write on, sharp at any zoom.
- **Pens of your own:** widths, dashes, a calligraphy nib, a highlighter, and colour sets that stay.
- **Shapes, graphs and symbols:** twenty shapes, graphs of the formulas you type, and anything you drew once, ready to use again.
- **Exports PDF** that stays sharp in print.

## Show how it's done

Start a **video** instead of a sketch, and your handwriting becomes clips that draw themselves, for lessons, explainers and talks.

- **Pauses disappear.** Take as long as you like while you write.
- **Fits your narration.** Type how many seconds it should take.
- **Fix mistakes without a trace.** Rub out a stroke and write it again: the new one takes its place in the order.
- **Ready for your video editor:** transparent ProRes 4444 or HEVC, or plain H.264, up to 4K at 60 fps.

![A video: two graphs that draw themselves](docs/images/video.png)

## Yours

- **Files stay files.** Your library is a folder you can open in Finder. No account, and the app never uses the network.
- **Hard to lose.** Everything saves itself, a crash can't damage a file, and deleting means moving to the Trash.
- **Free and open source.**

## Install

You need a Mac with Apple silicon and macOS 14 or later. This is version 0.8: it works well, but some things may still change before 1.0. Your files will keep opening. There is no download yet, so build it yourself, which takes a few minutes.
Install Apple's Command Line Tools if you don't have them (`xcode-select --install`), then run this in the project's folder:

```bash
scripts/build-app.sh
```

```bash
open build/Foolscap.app
```

Drag `build/Foolscap.app` to Applications to keep it.

## Start

1. Press **Sketch** in the sidebar and draw. A mouse or trackpad works too.
2. **E** is the eraser, **S** selects, and Space with a drag moves the paper.
3. Press **⌘E** for a PDF.

Press **?** in the app for all shortcuts. The [guide](docs/GUIDE.md) explains the rest, [videos](docs/GUIDE.md#videos) included.

## Work on it

Swift, AppKit, SwiftUI and Metal, without dependencies.

- [Contributing](CONTRIBUTING.md): building, testing, and what matters here
- [How it works inside](docs/ARCHITECTURE.md)
- [File format](docs/FILE-FORMAT.md)
- [Changelog](CHANGELOG.md)

## The name

Foolscap is an old paper size. It is named after its watermark, a jester's cap with bells.

(It has nothing to do with the Python library of the same name.)

## License

Copyright © 2026 The Foolscap contributors

Foolscap is free software: you can redistribute it and/or modify it under the terms of the [GNU General Public License](LICENSE) as published by the Free Software Foundation, either version 3 of the License, or (at your option) any later version. It comes without any warranty.

In short: use it, study it, change it and share it. If you pass on your own version, its code has to be free under the same license. What you draw with it is yours.
