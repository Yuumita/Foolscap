<img src="docs/images/icon.png" width="80" alt="">

# Foolscap

A sketching and note-taking app for the Mac, made for pen tablets. It can also export your handwriting as video.

![Notes on a PDF](docs/images/sketch.png)

## Features

- Endless canvas, endless page, or A4, Letter and wide pages
- Write on pictures and PDFs
- Pressure, dashed and dotted lines, calligraphy nib, highlighter, your own colour sets
- 20 shapes, and graphs from formulas
- Straightens lines, circles, triangles and parallelograms you draw by hand (can be turned off)
- PDF export
- Video export: handwriting that draws itself, with the pauses removed. ProRes 4444 or HEVC with transparency, or H.264, up to 4K at 60 fps

Files save automatically to normal folders of your choice. The app doesn't use the network.

![A video project](docs/images/video.png)

## Install

Requires a Mac with Apple silicon and macOS 14 or later. There is no download yet, so you have to build it (tested with Swift 6.3):

```bash
xcode-select --install   # if you don't have Apple's Command Line Tools
git clone https://github.com/Yuumita/Foolscap.git
cd Foolscap
scripts/build-app.sh
open build/Foolscap.app
```

To keep it, move `build/Foolscap.app` to Applications.

## Documentation

- [Guide](docs/GUIDE.md) (press **?** in the app for shortcuts)
- [Contributing](CONTRIBUTING.md)
- [Architecture](docs/ARCHITECTURE.md)
- [File format](docs/FILE-FORMAT.md)
- [Changelog](CHANGELOG.md)

## License

Copyright © 2026 The Foolscap contributors. [GPL-3.0-or-later](LICENSE).

Not related to the Python library of the same name.
