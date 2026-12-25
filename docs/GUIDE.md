# Guide

- [Library and workspaces](#library-and-workspaces)
- [Sketches](#sketches)
- [Videos](#videos)
- [Fixing things](#fixing-things)
- [Matching your narration](#matching-your-narration)
- [Sharing a file](#sharing-a-file)
- [In DaVinci Resolve](#in-davinci-resolve)
- [Maths](#maths)
- [Make it yours](#make-it-yours)
- [Pen tablet](#pen-tablet)

## Library and workspaces

The sidebar on the left (⌘L) lists your sketches and videos. Click one to show it in the window, ⌘-click to open it in a second window next to the first. Double-click to rename, right-click for everything else.

The name at the top is the current **workspace**. Click it to switch, make a new one, or change its name and colour. Search looks through all of them.

Workspaces are ordinary folders in `Movies/Foolscap Library`. You can choose another folder in Settings (⌘,).

### Your files are safe

- **Everything saves itself**, a few seconds after you write, and when you switch files, close or quit.
- **The last saved version is only replaced once the new one is complete.** A crash or a power cut can cost the last few seconds, never the file.
- **Delete moves to the Trash.** Get a file back with Finder.
- **File → Earlier Versions** lists the versions macOS has kept of a file. Choosing one opens it as a copy. The file itself stays as it is.
- **If saving fails**, for instance because the disk is full, every window says so. Keep the app open: it tries again every few seconds, or press **Save a Copy** to put the file on another disk.
- For a backup of everything, copy the library folder, or let Time Machine do it.

## Sketches

Press ⇧⌘N, or **Sketch** in the sidebar.

- **Paper** (right-hand panel) can be changed at any time. The ink stays where it is.
  - **Endless page:** fixed width, no end. Set the width with the slider below.
  - **Endless canvas:** goes on in every direction.
  - **A4, Letter or wide pages.** Ink past the edge of a page looks faded and isn't printed.
- **Move around** by scrolling, by holding Space and dragging, or with the hand tool (M). Home and End jump to the start and end of your writing.
- **Write on pictures and PDFs:** see below.
- **Export PDF** with ⌘E. An endless sketch becomes one long page, or A4 or Letter pages that break between lines of writing. Choose the background you see, or white, where white ink turns black.

### Pictures and PDFs

Drop them on the canvas, paste them, or press **Picture or PDF** below the sketch (⇧⌘I). Ink always goes on top, and the eraser only takes ink.

- **Pictures** land where you drop them, or in the middle of the screen. Drag to move, pull a corner to resize.
- **PDFs** get a page each in a sketch with pages, starting on the page you're on if it's blank, otherwise behind it. On an endless page they are as wide as the page. They stay sharp at any zoom. A small one-page PDF, such as a plot, counts as a picture.
- **A whole PDF as a new sketch:** File → New Sketch from PDF. Insert blank pages between its pages (⌘Return) when you need more room.
- **Locked** things are part of the paper: you can't move or delete them by accident, and selecting ignores them. PDF pages start out locked. To change one, tap an empty spot on it with Select (S) and press **Unlock**. **Lock** does the same for pictures.
- Exported PDFs keep the original pages, including text you can search.

The sketch holds its own copy, so you can move or delete the original.

### Map and pages

At the bottom of the sidebar, an endless sketch shows a **map**. Click or drag in it to go somewhere. In a very long sketch it shows the part around you and moves along.

A sketch with pages shows its **pages** there instead. Click one to go to it, drag it to move it, right-click to insert, duplicate or delete. The same actions are in the Page menu and behind the page number below the sketch.

The ⋯ button moves the map to the settings panel, or hides it.

- **Page Up / Page Down** go to the previous and next page.
- **⌘Return** inserts a page after this one, **⇧⌘Return** before it.
- **One page at a time:** the book button below the sketch. Scroll past the edge or press ← → to turn the page.
- Writing on the grey page after the last one adds it.

### Zoom

Click the percentage below the sketch, or in a video the word **Fit** above the clips. What you fitted stays fitted when panels or the window change size.

| Key | Zoom |
| --- | --- |
| F or ⌘0 | Fit: the page, or the width of an endless page, or all ink on an endless canvas |
| ⌘1 | Actual size |
| ⌘2 | Fit width |
| ⌘3 | Fit everything |

### Copying

Copied ink and pictures paste into any other sketch, where you can see it, and into other apps as a sharp picture without a background. Sketches and videos are separate: a sketch only keeps the drawing, not how it was written, so its ink can't be pasted into a video, or the other way round. Videos don't take pictures either.

## Videos

1. **Write.** Take as long as you like. Pauses between strokes, and pauses with the pen held still, never reach the clip.
2. **Press N** when you get to the next thing you'll say. That starts a new clip on the same board. Each clip becomes one video file.
3. **Press Space** to see the clip exactly as it will export. ⇧Space plays the whole board.
4. **Press ⌘E.** Only clips that changed are exported.
5. **Drag clips** from the strip at the bottom straight into your editor.

All clips have the same frame, so when you stack them in the editor everything sits exactly where you wrote it.

### Fixed ink

Some things should be there before the writing starts: axes, a table, the question you're about to answer. Press **X**, or the pin next to the play controls, and what you write is **fixed**: complete in the clip's first frame, taking no time. Meanwhile the ink that draws itself is dimmed, so you can tell the two apart. Press X again to go on writing normally.

Already written? Select it and press X, or **Make fixed**. **Animate** turns it back, in its old place in the order. Click "3 fixed" next to the pin to select a clip's fixed ink.

Fixed ink belongs to its clip. A clip with nothing else is a still picture.

## Fixing things

- **Rub out a stroke** with E, or by holding the pen's side button. Whole strokes disappear.
- **Rewrite in the same spot** and the new ink takes the old ink's place in the order. A dotted outline marks the spot. Fix a typo at the start of a line and it still draws at the start, not at the end. Esc dismisses the outline.
- **Insert something** by dragging the playhead to the moment you want and writing. Esc returns to the end.
- **Select** with S, then circle or tap strokes. Move, resize, recolour, copy, or change when they draw.
- **Split or merge** clips if you forgot to press N: K cuts at the playhead, right-click a clip to merge.
- Undo goes back hundreds of steps.

## Matching your narration

- **Length** (above the clip strip): type `4.5` and the writing takes exactly 4.5 seconds. It's redrawn, not slowed down, so it stays smooth. The lock icon releases it.
- **Speed** changes everything at once. **Even pace** goes from your hand's own rhythm to one constant pen speed. **Pen lift** is the gap between strokes; set it to 0 for none at all.
- **Hold at end** keeps the finished writing on screen. Trim it in the editor.

Change something, press ⌘E, and the file is replaced under the same name, so the clip in your edit can pick up the new version.

## Sharing a file

Send the `.foolscap` or `.sketchpad` file itself: pictures and PDFs are inside. A video file remembers the full path of its export folder, which contains your macOS user name, so think twice before you publish one. Opened on another Mac, it exports to a new folder in Movies.

## In DaVinci Resolve

The default is ProRes 4444 with an alpha channel at 3840 × 2160, 60 fps. Set the frame rate to match your timeline.

- **One track per clip** (default): each clip contains only its own ink. Best for adding separate effects. Extend the hold to keep writing on screen.
- **Single track:** turn on "Start with earlier clips visible". Each clip continues from the one before, so you can lay them end to end.
- **Dark or jagged rim around the ink?** The clip's alpha mode doesn't match the file. Right-click it in the media pool, open Clip Attributes and set Alpha mode to match the app's Alpha setting (Straight by default), or switch the setting in the app.

White ink is the easiest to recolour later.

## Maths

### Graphs

Press **Y**, type a formula in the settings panel, and drag a box on the canvas. **Draw it here** puts the graph in the middle instead. It is ordinary ink, so in a video it draws itself, and you can erase, move and recolour it.

| Type | To get |
| --- | --- |
| `x^2 - 2`, `sin 2x`, `e^(-x^2)`, `abs x`, `√(1 - x²)` | y as a function of x |
| `x = 2` | a vertical line |
| `x^2 + y^2 = 1`, `y^2 = x^3 - x` | an equation |
| `r = 1 + cos θ` (or `t`) | polar coordinates |
| `(cos 3t, sin 2t)` | a path |

- `2x` and `x sin x` need no multiplication sign. `log` is to base 10, `ln` is natural. `pi`, `π` and `e` work everywhere, also in the ranges: x from `-2pi` to `2pi` puts the marks at parts of π.
- Up to six formulas share a graph, each in a colour of its own.
- **Fit y to the curves** chooses the height for you. **Same scale both ways** keeps circles round.
- **Axes there from the start** (videos) makes only the curves draw themselves.
- Numbers on the axes are up to you and your pen.

### Shapes

Click the shape in the tool bar for all twenty: arrows, polygons, angles, axes, number lines, 3D axes, grids, matrix brackets, braces, boxes, cylinders and spheres. Some have settings, such as the number of sides or rows.

- Single keys: **L** line, **A** arrow, **R** rectangle, **O** ellipse, **Y** graph. Give the others keys of their own in Settings.
- Hold ⇧ for squares, circles and lines at 45°. Angles go in steps of 15°, and 90° gets a square.
- **Snap to the guides** (U) makes the ends of shapes jump to the dots or lines on the canvas. Hold ⌘ to do the opposite once.
- Right-click a shape to keep it in the tool bar.

### My symbols

Select something you wrote and press **Keep**. It is then one click away under **My symbols**, in every video or every sketch. Each kind has a collection of its own. Right-click a symbol to move it to the front or remove it.

## Make it yours

- **Pens:** set the width, pressure, smoothing, a solid, dashed or dotted line, and a round or calligraphy nib. Press + under **My pens** to keep the combination.
- **Ink colours:** right-click a colour in the tool bar to change it. Your changes go into a colour set of your own, which stays until you delete it. The ready-made sets never change. Switch between sets with the button under the colours; name them in Settings.
- **Canvas:** five backdrops, pure white included, or any colour of your own, and dots, lines, grid, graph paper or isometric guides with adjustable spacing and strength.
- **Settings (⌘,):** eight themes, accent colours, tools on the left or right, the pen pointer, colour sets, and where the map goes.
- **Shortcuts:** every single-key shortcut can be changed in Settings. They also work with keyboards that don't have Latin letters.
- **Fold up** the parts of the settings panel you don't need with a click on their title.
- **Use for new sketches** or **Use for new videos** makes the current file's settings the starting point for the next ones.
- **Tab** leaves only the canvas and a small toolbar at the top. Settings can hide that as well.

## Pen tablet

Pressure works with any tablet whose driver is running. The bar under Pen settings moves as you press. If it doesn't, allow the tablet's driver under System Settings → Privacy & Security → Accessibility and Input Monitoring.

Everything common is a single key, so you can put N, E, Space and ⌘Z on the tablet's express keys. Press ? for the full list.

- Hold the pen still at the end of a line to straighten it, or hold ⇧ while drawing.
- Pinch to zoom in for small writing, F to fit again.
