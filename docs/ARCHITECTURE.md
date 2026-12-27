# Architecture

Two targets, no dependencies:

- `FoolscapCore`: strokes, timing, editing rules, rendering, export. No UI.
- `Foolscap`: the app. AppKit for documents, windows and the canvas, SwiftUI for the panels.

## Main ideas

- **Strokes are immutable.** An edit creates a new stroke with a new id. Undo keeps the old project, and caches only compare ids.
- **Ink is geometry.** A stroke is a chain of round-capped capsules (`StrokeGeometry`). The screen, video frames and thumbnails use the same Metal renderer. PDFs use the same geometry as outlines.
- **A clip is a function of time.** `ClipTiming` places strokes end to end, without pauses, and says how much of each is drawn at time *t*. Preview and export both use it.
- **Sketches don't store timing.** This keeps long sketches small. It's also why ink can't be copied between sketches and videos.
- **Writing has priority.** While the pen is down, only the current stroke is redrawn, and after it only its surroundings. The main thread never waits for the screen while you write. Thumbnails, the map and the file list wait until the pen rests (`PenActivity`), and files are written in the background.

## FoolscapCore

| File | Purpose |
| --- | --- |
| `Stroke`, `StrokeGeometry`, `Shape` | Points, smoothing, pressure, dashes, hit testing, shapes |
| `Project`, `Pages`, `Gaps`, `Placement` | The document and its editing rules |
| `ProjectFile`, `Limits` | Reading and writing files, see [File format](FILE-FORMAT.md) |
| `Timing`, `Performance`, `ClipExporter` | Strokes over time, video export |
| `InkRenderer`, `Shaders` | Metal. Shaders are compiled at launch, so building doesn't need Xcode |
| `PDFExporter` | Vector PDFs and page breaks |
| `Pictures`, `PictureTiles`, `PicturePlacement` | Pictures and PDF pages under the ink |
| `Formula`, `Plot`, `Graph` | Formulas to curves |
| `Straighten`, `ShapeRecognition` | Recognises lines and simple shapes drawn by hand |
| `Library`, `LinkedFolder` | Workspaces and files on disk, cleanup after a crash |
| `OverviewMap` | Map calculations |

## Foolscap

| File | Purpose |
| --- | --- |
| `EditorModel` | One open file: tools, selection, undo, playback, export |
| `CanvasView`, `LiveStroke` | Pen input and drawing |
| `EditorView`, `Inspector`, `TimelinePanel`, `SketchBar`, `LibrarySidebar`, `Overview`, `Shapes` | Panels |
| `ProjectDocument`, `EditorWindowController`, `SavingTrouble`, `EarlierVersions` | Documents, saving, save errors |
| `LibraryModel`, `LibraryDrag`, `LibraryFolder` | Sidebar contents, switching files, dragging them, choosing folders |
| `Preferences`, `SettingsWindow`, `Shortcuts`, `Theme`, `Symbols` | User settings |
| `Testing/` | UI test harness, debug builds only |

## UI tests

`scripts/ui-check.sh` starts copies of the app that test themselves with simulated pen input and real clicks. It also tests full disks, deleted files, crashes while saving, and memory leaks. Each part has its own settings and library, so your files aren't touched.
