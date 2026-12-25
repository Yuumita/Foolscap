# File format

Sketches end in `.sketchpad`, videos in `.foolscap` (`.sketchapp` before version 0.8). Both contain a `Project` ([Project.swift](../Sources/FoolscapCore/Project.swift)).

## Layout

Without pictures, a file is plain JSON. With pictures, it looks like this ([ProjectFile.swift](../Sources/FoolscapCore/ProjectFile.swift)):

```
"SKETCH5\n"                  8 bytes
picture files                one after another, exactly as they were added
project                      JSON
list of picture files        JSON: [{ id, kind: "image" | "pdf", offset, length }]
length of the project        8 bytes, little-endian
length of the list           8 bytes, little-endian
"SKETCH5\n"                  8 bytes
```

Pictures come first because they never change. Saving clones the old file, cuts off everything behind the pictures and writes
only that part again. The `id` of a picture file is the SHA-256 of its content.

## Project

| Field | Meaning |
| --- | --- |
| `version` | The oldest version of the format that can read this file: 6 with `custom` paper, otherwise 5 with pictures and 4 without. Newer ones are refused with a message |
| `kind` | `clips` (a video) or `sketch`. Missing in the oldest files, which are all videos |
| `boards` | Each has `clips`, and each clip has `strokes`. A sketch keeps all its ink in one clip |
| `pictures` | Sketches only. `file` is the id from the list, `frame` is `[x, y, width, height]` |
| `aspect`, `export`, `pacing` | Frame, format and motion of a video |
| `paper`, `stripWidth`, `pageCount`, `pdf` | Pages of a sketch, and how it is exported |
| `customPage` | `[width, height]` of the pages if `paper` is `custom` |
| `backdrop`, `customBackdrop`, `guides`, `guideSpacing`, `guideStrength` | Canvas appearance |
| `exportFolder`, `exports` | Where clips were exported to, and what was exported last. `exportFolder` is a full path |
| `nextClipNumber` | For naming the next clip |

`exports` is a list that alternates between a clip's id and its record. That is how Swift writes dictionaries with such keys.

## Strokes

Canvas units: a video frame is 1080 on its short side, and pages have 150 units to the inch. y points down.

| Field | Meaning |
| --- | --- |
| `id` | Changes whenever the stroke does, so an id always stands for the same content |
| `kind` | `pen` or `highlighter` |
| `samples` | Points of a stroke that knows how it was written: x, y, pressure (0 to 1), seconds since the pen touched down |
| `shape` | Points of a stroke that doesn't: x, y, pressure. New ink in sketches is like this |
| `color` | `r`, `g`, `b` from 0 to 1, sRGB |
| `width` | At medium pressure |
| `smoothing`, `pressureResponse`, `nib`, `lineStyle`, `fixed` | How it is drawn. Left out where they have their usual value, except the first two |

Points are 32-bit little-endian floats, packed and written as Base64. A stroke has either `samples` or `shape`.

## Rules

- **Old files must open unchanged.** New fields are optional and have a default. `CompatibilityTests` checks this with files from earlier versions.
- **Raise the version only when older apps would lose something** by opening and saving the file.
- **Reading never crashes.** Impossible numbers are clamped to the limits in [Limits.swift](../Sources/FoolscapCore/Limits.swift), impossible points are left out,
  and files that can't be understood are refused and left alone. `DamagedFileTests` checks this.
