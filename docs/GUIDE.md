# Guide

- [Library](#library)
- [Sketches](#sketches)
- [Videos](#videos)
- [Editing](#editing)
- [Graphs, shapes and symbols](#graphs-shapes-and-symbols)
- [Settings](#settings)
- [Pen tablet](#pen-tablet)

## Library

The sidebar (⌘L) lists your sketches and videos. Click to open, ⌘-click to open in a second window, double-click to rename, right-click for more.

Drag a file up or down to put the list in your own order. New files come first. To sort the list by date or name instead, click the workspace name and choose **Sort By**; **My Order** brings your order back.

Drag the right edge of the sidebar to make it wider, for long names. Double-click the edge for the usual width.

Files are grouped into workspaces. Click the workspace name at the top to switch, add or rename one. Search covers all of them.

To move a file to another workspace, drag it: the other workspaces appear below the list. Or right-click it and choose **Move to**. Dragging a file to Finder or another app makes a copy.

Workspaces are normal folders in `Movies/Foolscap Library`. The app asks about this folder when you first open it, and you can change it in Settings (⌘,). To back everything up, copy that folder.

A workspace can also be any other folder:

- **Add Folder as Workspace** in the workspace menu uses a folder you already have. Nothing in it is moved.
- **New Workspace → Other Place** makes a new one somewhere else.
- **Remove from This List** takes it off the list. The folder and its files stay.

macOS may ask whether Foolscap can use a folder such as Documents. Choose Allow. If you didn't, change it in System Settings → Privacy & Security → Files & Folders.

- Files save automatically.
- Deleted files go to the Trash.
- **File → Earlier Versions** lists older versions of a file and opens them as copies.
- If saving fails, for example because the disk is full, every window shows a warning. Keep the app open: it keeps trying. **Save a Copy** saves to another disk.

A `.sketchpad` or `.foolscap` file contains its pictures and PDFs, so you can send it as it is. Video files also contain the path of their export folder, which includes your macOS user name.

## Sketches

Press ⇧⌘N, or **Sketch** in the sidebar.

Choose the paper in the right-hand panel. You can change it at any time.

- **Endless page:** fixed width, no end
- **Endless canvas:** no edges
- **A4, Letter or wide pages:** ink outside the page looks faded and isn't exported

Move around by scrolling, by holding Space and dragging, or with the hand tool (M). Home and End go to the start and end of your writing.

### Pictures and PDFs

Drop or paste them onto the canvas, or press **Picture or PDF** (⇧⌘I). Ink is always on top, and the eraser only affects ink.

- Drag a picture to move it, or a corner to resize it.
- In a sketch with pages, each PDF page gets its own page. In a blank sketch, the pages take the size of the PDF's. On an endless page, PDFs are as wide as the page. A small one-page PDF is treated as a picture.
- **File → New Sketch from PDF** opens a whole PDF as a new sketch, with pages of the same shape.
- PDF pages start out locked, so you can't move them by accident. To unlock one, tap an empty spot on it with Select (S) and press **Unlock**.

The sketch keeps its own copy of the file.

### Pages and map

The bottom of the sidebar shows the pages, or a map if the paper is endless. Click to go somewhere. Drag a page to move it, right-click to insert, duplicate or delete it. The ⋯ button moves or hides this panel.

| Key | Action |
| --- | --- |
| Page Up / Page Down | Previous or next page |
| ⌘Return / ⇧⌘Return | Insert a page after or before this one |

Writing on the grey page at the end adds it. The book button below the sketch shows one page at a time; turn pages with ← → or by scrolling past the edge.

### Zoom

Pinch, or click the percentage below the sketch. In a video, click **Fit** above the clips.

| Key | Zoom |
| --- | --- |
| F or ⌘0 | Fit the page (its width if endless), or all ink on an endless canvas |
| ⌘1 | Actual size |
| ⌘2 | Fit width |
| ⌘3 | Fit everything |

### Export and copy

⌘E exports a PDF. An endless sketch becomes one long page, or A4 or Letter pages that break between lines of writing. With a white background, white ink turns black. Text in PDFs you added stays searchable.

Copied ink can be pasted into other sketches, and into other apps as a picture. It can't be pasted between sketches and videos, because sketches don't store how the ink was written.

## Videos

1. Write. Pauses are left out.
2. Press **N** to start a new clip on the same board. Each clip is exported as its own file.
3. Press **Space** to preview the clip, or ⇧Space for the whole board.
4. Press **⌘E** to export. Only clips that changed are exported again, under the same file name.
5. Drag the clips from the strip at the bottom into your video editor.

All clips have the same frame, so they line up when stacked.

**Splitting and merging:** K splits a clip at the playhead. Right-click a clip to merge it.

### Fixed ink

Fixed ink is there from the first frame, for example axes or a question. Press **X** or the pin, then write. Press X again to stop. You can also select existing ink and press **Make fixed** or **Animate**.

Fixed ink belongs to one clip. A clip with only fixed ink is a still picture.

### Timing

- **Length:** type `4.5` to make the writing take 4.5 seconds. The lock icon removes the setting.
- **Speed:** faster or slower overall.
- **Even pace:** from your own rhythm to a constant pen speed.
- **Pen lift:** the gap between strokes. 0 means none.
- **Hold at end:** how long the finished writing stays.

### In DaVinci Resolve

The default is ProRes 4444 with transparency, 3840 × 2160 at 60 fps. Set the frame rate to match your timeline.

- **One track per clip** (default): each clip has only its own ink.
- **Single track:** turn on **Start with earlier clips visible**, and place the clips end to end.
- **Dark or jagged edges around the ink:** the alpha mode is wrong. In the media pool, right-click the clip, open Clip Attributes and set the alpha mode to the one in the app (Straight by default).

White ink is the easiest to recolour.

## Editing

- **Erase** with E or the pen's side button. It removes whole strokes.
- **Select** with S, then circle or tap strokes to move, resize, recolour or copy them.
- **Straighten a line** by holding the pen still at its end, or by holding ⇧ while drawing.
- **Lines, circles, ellipses, triangles, rectangles and parallelograms** are straightened when you lift the pen, if you draw them in one stroke and larger than handwriting. The result is the same as from the shape tool. ⌘Z brings back your own stroke. Under Pen you can set the **Sensitivity**, or turn this off with **Straighten what I draw**.
  - Anything nearly round becomes a circle, and anything near a rectangle a proper one. For a flat ellipse or a slanted shape, draw it clearly so.
  - Low only takes large, clear shapes. High also takes small and careless ones, and sometimes a letter.

In videos, the order of strokes matters:

- New ink written where you erased something takes its place in the order. A dotted outline marks the spot; Esc dismisses it.
- To insert ink elsewhere, move the playhead there and write. Esc goes back to the end.

## Graphs, shapes and symbols

### Graphs

Press **Y**, type a formula in the panel and drag a box on the canvas, or press **Draw it here**. The result is normal ink.

| Type | Result |
| --- | --- |
| `x^2 - 2`, `sin 2x`, `e^(-x^2)`, `√(1 - x²)` | y as a function of x |
| `x = 2` | Vertical line |
| `x^2 + y^2 = 1` | Equation |
| `r = 1 + cos θ` (or `t`) | Polar coordinates |
| `(cos 3t, sin 2t)` | Path |

- `log` is base 10, `ln` is natural. `pi`, `π` and `e` also work in the ranges.
- A graph can have up to six formulas.
- **Fit y to the curves** picks the height. **Same scale both ways** keeps circles round.
- **Axes there from the start** (videos) animates only the curves.

### Shapes

Click the shape in the tool bar for all 20. Right-click one to keep it in the tool bar.

- **L** line, **A** arrow, **R** rectangle, **O** ellipse. You can assign more keys in Settings.
- ⇧ makes squares and circles, and lines at 45°.
- **U** snaps shapes to the guides. Hold ⌘ to do the opposite once.

### My symbols

Select ink and press **Keep** to reuse it in other files. Sketches and videos have separate collections. Right-click a symbol to move it to the front or remove it.

## Settings

- **Pens:** width, pressure, smoothing, line style and nib. **+** under **My pens** saves the combination.
- **Colours:** right-click a colour to change it. Changes go into your own colour set; the built-in sets stay as they are.
- **Canvas:** backdrop colour, and dots, lines, grid, graph paper or isometric guides.
- **Use for new sketches / videos:** makes the current file's settings the default.
- **Settings window (⌘,):** themes, accent colour, tool bar side, pen pointer, colour sets, map position, library folders, and all single-key shortcuts.
- **Tab** hides everything except the canvas and a small toolbar.

## Pen tablet

Any tablet with pressure works while its driver is running. The bar under the pen settings shows the pressure. If it doesn't move, allow the driver in System Settings → Privacy & Security, under Accessibility and Input Monitoring.

N, E, Space and ⌘Z are useful on the tablet's express keys.
