# How it works inside

Two targets, no dependencies:

- **`FoolscapCore`** is the engine. It knows nothing about windows and can be tested on its own.
- **`Foolscap`** is the app: AppKit for documents, windows and the canvas, SwiftUI for the panels.

## Ideas that everything rests on

**Strokes never change.** An edit makes a new stroke with a new id. So an id stands for exact content, and undo is just keeping the
old project. Caches, small pictures and "has this clip changed since its export?" only ever compare ids.

**Ink is geometry, not pixels.** A stroke is a chain of round-capped capsules (`StrokeGeometry`). The screen, video frames and small
pictures come from the same Metal renderer, and PDFs from the same chain as outlines. That's why they match.

**A clip is a function of time.** `ClipTiming` lays strokes end to end and says how much of each is drawn at time *t*. Pauses are never
in it. The preview asks for the current time and the exporter for every frame, so what you see is what you export.

**Sketches forget how they were written.** Their ink has no times. That keeps long sketches small, and it's why ink can't move between
sketches and videos.

**Writing comes first.** While the pen is down, only the stroke under it is redrawn. Small pictures, the map and saving wait for the pen
to rest (`PenActivity`). Panels compare what they show (`InspectorState`, `ToolRail`) and aren't rebuilt after every stroke.

## FoolscapCore

| File | What it does |
| --- | --- |
| `Stroke`, `StrokeGeometry`, `Shape` | Points, smoothing, width from pressure, dashes, hit testing, ready-made shapes |
| `Project`, `Pages`, `Gaps`, `Placement` | The document and the rules for editing it |
| `ProjectFile`, `Limits` | Reading and writing files, see [File format](FILE-FORMAT.md) |
| `Timing`, `Performance`, `ClipExporter` | Strokes over time, and video files |
| `InkRenderer`, `Shaders` | Metal. Shaders are compiled at launch, so Xcode isn't needed to build |
| `PDFExporter` | Vector PDFs, and page breaks between lines of writing |
| `Pictures`, `PictureTiles`, `PicturePlacement` | Pictures and PDF pages under the ink, sharp at any zoom |
| `Formula`, `Plot`, `Graph` | From typed maths to curves |
| `Library` | Workspaces and files on disk, and clearing up after a crash |
| `OverviewMap` | The arithmetic behind the map |
| `FormerName` | Brings settings and symbols along from when the app was called SketchApp |

## Foolscap

| File | What it does |
| --- | --- |
| `EditorModel` | One open file: tools, selection, undo, playback, export |
| `CanvasView`, `LiveStroke` | Pen input and drawing |
| `EditorView`, `Inspector`, `TimelinePanel`, `SketchBar`, `LibrarySidebar`, `Overview`, `Shapes` | The panels |
| `ProjectDocument`, `EditorWindowController`, `SavingTrouble`, `EarlierVersions` | Documents, saving, and what to do when that fails |
| `LibraryModel` | What the sidebar shows, and switching files in a window |
| `Preferences`, `SettingsWindow`, `Shortcuts`, `Theme`, `Symbols` | What belongs to you rather than to a file |
| `Testing/` | The harness, in debug builds only |

## The harness

`scripts/ui-check.sh` starts real copies of the app and lets each one test itself. It moves a made-up pen, clicks real buttons
(found through accessibility, sent as real events), and looks at the result. It also fills the disk, deletes files while they are open,
kills the app during saves, and checks that closed files leave memory.

Each part runs as an app of its own, with its own settings and a library in the output folder. Your files are never touched.
