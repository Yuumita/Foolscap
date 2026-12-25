import CoreGraphics
import simd

/// Where pasted ink goes. Ink that is already in a sensible place stays exactly there, so copying
/// between clips lines up. Anything else is brought to where you are looking.
public enum Placement {
    /// - Parameters:
    ///   - box: bounds of the ink being pasted.
    ///   - visible: the part of the canvas on screen.
    ///   - frame: the video frame, or nil for a sketch.
    public static func transform(for box: CGRect, visible: CGRect, frame: CGRect?) -> InkTransform {
        guard box.width.isFinite, box.height.isFinite, !box.isNull else { return .identity }
        guard let frame else {
            guard !visible.isEmpty else { return .identity }
            // In a sketch, staying put is fine as long as you can see it land.
            return visible.contains(CGPoint(x: box.midX, y: box.midY)) ? .identity : centred(box, in: visible, scale: 1)
        }
        // Handwriting that runs a little over the edge was probably meant to.
        if frame.insetBy(dx: -24, dy: -24).contains(box) { return .identity }
        // Right after opening a file nothing is on screen yet. The frame is a safe place even then.
        let overlap = frame.intersection(visible)
        let area = overlap.isNull || overlap.width < 40 || overlap.height < 40 ? frame : overlap
        // Never enlarged: handwriting should keep the size it was written at when it can.
        let scale = min(1, area.width * 0.92 / max(box.width, 1), area.height * 0.92 / max(box.height, 1))
        return centred(box, in: area, scale: scale)
    }

    private static func centred(_ box: CGRect, in area: CGRect, scale: CGFloat) -> InkTransform {
        InkTransform(scale: Float(scale), offset: SIMD2(Float(area.midX - box.midX * scale), Float(area.midY - box.midY * scale)))
    }
}
