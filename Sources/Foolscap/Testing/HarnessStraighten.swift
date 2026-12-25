#if DEBUG
import AppKit
import FoolscapCore
import simd

/// Lines and shapes drawn by hand. Step by step through the app's own event loop, because undo depends on it.
extension Harness {
    func checkStraightening(_ controller: EditorWindowController, _ window: NSWindow) {
        let preferences = Preferences.shared
        var model: EditorModel { controller.model }
        var canvas: CanvasView { controller.canvas }
        var strokes: [Stroke] { model.activeClip.strokes }
        var drawn: [Stroke] = []
        func hand(_ corners: [SIMD2<Float>]) {
            // Many points in between, so that the corners stay corners, off by a little.
            var path: [SIMD2<Float>] = []
            for (a, b) in zip(corners, corners.dropFirst()) {
                for i in 0..<12 { path.append(a + (b - a) * Float(i) / 12 + SIMD2(3 * sinf(Float(path.count)), 3 * cosf(Float(path.count) * 1.3))) }
            }
            draw(canvas, path + [corners.last! + SIMD2(6, 4)])
        }
        func circle(_ center: SIMD2<Float>, _ radius: Float) { hand((0...24).map { center + radius * SIMD2(cosf(Float($0) * .pi / 12), sinf(Float($0) * .pi / 12)) }) }
        func isLevel(_ stroke: Stroke?) -> Bool { stroke.map { s in s.points.allSatisfy { abs($0.y - s.points[0].y) < 0.01 } } ?? false }
        func roundness(_ stroke: Stroke?) -> Float {
            guard let stroke else { return .infinity }
            let c = SIMD2(Float(stroke.bounds.midX), Float(stroke.bounds.midY)), r = stroke.points.map { simd_distance($0.position, c) }
            return r.max()! - r.min()!
        }
        let line: [SIMD2<Float>] = [SIMD2(200, 200), SIMD2(460, 206), SIMD2(760, 202)]
        UserDefaults.standard.set(0, forKey: EditorModel.straightenHints)
        var switched = 0

        inTurn([
            (0.1, { hand(line) }),
            (0.1, {
                self.check(strokes.count == 1 && !isLevel(strokes.last), "with the setting off, a line stays as it was drawn")
                self.readTheWindow()
                self.tap("Straighten what I draw", in: window)
                self.settle(0.2)
                self.check(preferences.straightens, "the settings panel turns it on")
                model.erase(Set(strokes.map(\.id)))
            }),
            (0.1, { hand(line) }),
            (0.1, {
                self.check(strokes.count == 1 && isLevel(strokes.last), "a line becomes straight and level")
                self.check(model.toast?.text.contains("⌘Z") == true, "and it says how to get your own back (\(model.toast?.text ?? "nothing"))")
                self.check(model.undoManager?.undoActionName == "Straighten", "undo is about that")
                model.undoManager?.undo()
            }),
            (0.1, {
                self.check(strokes.count == 1 && !isLevel(strokes.last), "undoing once brings back the line as drawn")
                model.undoManager?.undo()
            }),
            (0.1, {
                self.check(strokes.isEmpty, "undoing again takes it away")
                model.undoManager?.redo()
            }),
            (0.1, { model.undoManager?.redo() }),
            (0.1, {
                self.check(strokes.count == 1 && isLevel(strokes.last), "redo goes the same way")
                circle(SIMD2(500, 500), 130)
            }),
            (0.1, {
                self.check(strokes.count == 2 && roundness(strokes.last) < 1.5, "a circle becomes round (off by \(roundness(strokes.last)))")
                self.check(strokes.last.map { s in s.pressureResponse == 0 && s.smoothing == 0 && s.points.allSatisfy { $0.p == 0.5 } } == true, "and is the same as one from the shape tool")
                hand([SIMD2(900, 350), SIMD2(1100, 640), SIMD2(760, 650), SIMD2(900, 350)])
            }),
            (0.1, {
                self.check(strokes.count == 3 && strokes.last?.smoothing == 0, "a triangle gets straight sides")
                hand([SIMD2(1300, 300), SIMD2(1640, 306), SIMD2(1630, 520), SIMD2(1296, 512), SIMD2(1300, 300)])
            }),
            (0.1, {
                let box = strokes.last?.bounds ?? .zero
                self.check(strokes.count == 4 && strokes.last?.points.allSatisfy { p in
                    [box.minX + 3.5, box.maxX - 3.5].contains { abs($0 - CGFloat(p.x)) < 3 } || [box.minY + 3.5, box.maxY - 3.5].contains { abs($0 - CGFloat(p.y)) < 3 }
                } == true, "a rectangle gets right angles")
                hand([SIMD2(1360, 640), SIMD2(1700, 640), SIMD2(1580, 860), SIMD2(1240, 860), SIMD2(1360, 640)])
            }),
            (0.1, {
                self.check(strokes.count == 5 && strokes.last?.smoothing == 0, "and a slanted one becomes a parallelogram")
                drawn = strokes
                self.write(canvas, "eipx2S3d+=", at: SIMD2(200, 780), height: 70)
            }),
            (0.1, {
                self.check(strokes.count > drawn.count + 10 && strokes.dropFirst(5).allSatisfy { $0.smoothing > 0 }, "handwriting stays as it is")
                self.screenshot(window, "60-straightened")
                // Between two others in the drawing order.
                model.seek(model.activeTiming.entries[1].end + 0.001)
                hand([SIMD2(200, 950), SIMD2(700, 955)])
            }),
            (0.1, {
                self.check(isLevel(strokes[2]) && strokes[3].id == drawn[2].id, "a line drawn at the playhead stays in its place")
                self.check(abs((model.transport.time ?? 0) - model.activeTiming.entries[2].end) < 0.01, "with the playhead behind it")
                model.seek(nil)
                model.toggleFixed()
                hand([SIMD2(800, 950), SIMD2(1300, 955)])
            }),
            (0.1, {
                self.check(isLevel(strokes.last) && strokes.last?.isFixed == true, "fixed ink stays fixed")
                model.toggleFixed()
                // Written over a gap, and straightened there.
                self.check(model.gaps.isEmpty, "no gaps so far")
                model.erase([drawn[1].id])
                circle(SIMD2(500, 500), 120)
            }),
            (0.1, {
                self.check(strokes[1].id != drawn[1].id && roundness(strokes[1]) < 1.5, "a circle drawn where one was erased takes its place")
                self.check(model.gaps.allSatisfy { $0.previous == strokes[1].id }, "and the next stroke there follows it")
                LibraryModel.shared.create(.sketch, in: controller)
            }),
            (0.6, {
                self.check(model.isSketch, "a sketch opens")
                circle(canvas.visibleArea.middle, 150)
            }),
            (0.1, {
                self.check(strokes.count == 1 && roundness(strokes.last) < 1.5 && strokes.last?.isTimed == false, "it works in sketches")
                model.tool = .highlighter
                let middle = canvas.visibleArea.middle
                hand([middle + SIMD2(-300, 200), middle + SIMD2(300, 206)])
                self.check(isLevel(strokes.last) && strokes.last?.kind == .highlighter, "and with the highlighter")
                model.tool = .pen
                self.pick("Straighten What I Draw", from: "Shape", in: window)
                switched = strokes.count
                self.check(!preferences.straightens, "the menu Shape turns it off")
                hand([middle + SIMD2(-300, 250), middle + SIMD2(300, 256)])
                self.check(strokes.count == switched + 1 && !isLevel(strokes.last), "and then nothing is straightened")
                self.screenshot(window, "61-straightened-sketch")
                preferences.straightens = true
                self.settle(0.2)
                self.readTheWindow()
                self.check(self.find("Sensitivity", in: window) != nil, "the sensitivity is next to it")
                preferences.sensitivity = .low
                switched = strokes.count
                circle(middle + SIMD2(0, -200), 50 / Float(canvas.viewScale))
            }),
            (0.1, {
                self.check(strokes.count == switched + 1 && roundness(strokes.last) > 1.5, "low leaves small circles alone")
                preferences.sensitivity = .medium
                circle(canvas.visibleArea.middle + SIMD2(0, -200), 50 / Float(canvas.viewScale))
            }),
            (0.1, {
                self.check(strokes.count == switched + 2 && roundness(strokes.last) < 1.5, "medium makes them round")
                self.finish()
            }),
        ])
    }
}

private extension CGRect {
    var middle: SIMD2<Float> { SIMD2(Float(midX), Float(midY)) }
}
#endif
