import CoreGraphics
import Foundation
import simd

/// What a document is for.
public enum ProjectKind: String, Codable, CaseIterable, Identifiable {
    /// Boards and clips with a timeline, exported as video.
    case clips
    /// Free sketching on an endless sheet, exported as PDF. Holds all its ink in a single clip. The ink
    /// doesn't know how it was written, so it can't be played.
    case sketch

    public var id: String { rawValue }
}

/// How a sketch is laid out. Ink never moves when this changes, only the page lines do.
public enum Paper: String, Codable, CaseIterable, Identifiable {
    /// Endless in every direction.
    case endless
    /// One page of a fixed width that goes on downwards for ever.
    case strip
    case a4, letter, wide
    /// Pages of any other size, such as those of a PDF. See `Project.customPage`.
    case custom

    public var id: String { rawValue }

    /// Size of the ready-made pages in canvas units. A4 and Letter are at 150 units per inch.
    public var standardSize: SIMD2<Float>? {
        switch self {
        case .endless, .strip, .custom: nil
        case .a4: SIMD2(1240, 1754)
        case .letter: SIMD2(1275, 1650)
        case .wide: SIMD2(1920, 1080)
        }
    }
}

/// A run of strokes that becomes one exported video file.
public struct Clip: Codable, Identifiable, Equatable {
    public var id: UUID
    public var name: String
    public var strokes: [Stroke]
    /// When set, the writing is stretched or squeezed to last exactly this many seconds.
    public var fixedDuration: Double?

    public init(id: UUID = UUID(), name: String, strokes: [Stroke] = [], fixedDuration: Double? = nil) {
        self.id = id
        self.name = name
        self.strokes = strokes
        self.fixedDuration = fixedDuration
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        strokes = try c.decode([Stroke].self, forKey: .strokes)
        let duration = try c.decodeIfPresent(Double.self, forKey: .fixedDuration)
        fixedDuration = duration.flatMap { $0.isFinite ? $0.clamped(to: Limits.clipDuration) : nil }
    }

    public static func == (a: Clip, b: Clip) -> Bool {
        a.id == b.id && a.name == b.name && a.fixedDuration == b.fixedDuration
            && a.strokes.count == b.strokes.count && zip(a.strokes, b.strokes).allSatisfy { $0.id == $1.id }
    }
}

/// One blank canvas. Its clips share the frame, so they line up when stacked in an editor.
public struct Board: Codable, Identifiable, Equatable {
    public var id: UUID
    public var clips: [Clip]

    public init(id: UUID = UUID(), clips: [Clip]) {
        self.id = id
        self.clips = clips
    }
}

public enum CanvasAspect: String, Codable, CaseIterable, Identifiable {
    case wide = "16:9"
    case tall = "9:16"
    case square = "1:1"
    case portrait = "4:5"
    case classic = "4:3"
    case cinema = "21:9"

    public var id: String { rawValue }

    /// Canvas units. The short side is always 1080, so ink widths feel the same in every format.
    public var size: SIMD2<Float> {
        switch self {
        case .wide: SIMD2(1920, 1080)
        case .tall: SIMD2(1080, 1920)
        case .square: SIMD2(1080, 1080)
        case .portrait: SIMD2(1080, 1350)
        case .classic: SIMD2(1440, 1080)
        case .cinema: SIMD2(2520, 1080)
        }
    }
}

/// How strokes are turned into motion. Pauses between strokes are never kept.
public struct Pacing: Codable, Equatable {
    /// 1 = the speed of your hand.
    public var speed: Double
    /// 0 = your hand's rhythm, 1 = the pen moves at one constant speed.
    public var evenness: Double
    /// Seconds of pen-in-the-air between strokes.
    public var penLift: Double

    public init(speed: Double = 1, evenness: Double = 0.4, penLift: Double = 0.03) {
        self.speed = speed
        self.evenness = evenness
        self.penLift = penLift
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        speed = try c.decode(Double.self, forKey: .speed).clamped(to: 0.01...100, or: 1)
        evenness = try c.decode(Double.self, forKey: .evenness).clamped(to: 0...1, or: 0.4)
        penLift = try c.decode(Double.self, forKey: .penLift).clamped(to: 0...60, or: 0.03)
    }
}

public enum FrameRate: String, Codable, CaseIterable, Identifiable {
    case f23976 = "23.976"
    case f24 = "24"
    case f25 = "25"
    case f2997 = "29.97"
    case f30 = "30"
    case f50 = "50"
    case f5994 = "59.94"
    case f60 = "60"

    public var id: String { rawValue }

    public var fraction: (frames: Int32, seconds: Int64) {
        switch self {
        case .f23976: (24000, 1001)
        case .f24: (24, 1)
        case .f25: (25, 1)
        case .f2997: (30000, 1001)
        case .f30: (30, 1)
        case .f50: (50, 1)
        case .f5994: (60000, 1001)
        case .f60: (60, 1)
        }
    }

    public var value: Double { Double(fraction.frames) / Double(fraction.seconds) }
}

public enum ExportFormat: String, Codable, CaseIterable, Identifiable {
    case prores4444
    case hevcAlpha
    case h264

    public var id: String { rawValue }
    public var isTransparent: Bool { self != .h264 }
    public var fileExtension: String { self == .h264 ? "mp4" : "mov" }
}

/// How colour is stored in semi-transparent edge pixels. The editor has to be told the same thing,
/// otherwise ink gets a dark or a bright rim.
public enum AlphaStyle: String, Codable, CaseIterable, Identifiable {
    case straight
    case premultiplied

    public var id: String { rawValue }
}

public struct ExportSettings: Codable, Equatable {
    public var format: ExportFormat
    public var alpha: AlphaStyle
    /// Pixels on the frame's short side: 1080, 1440 or 2160.
    public var shortSide: Int
    public var frameRate: FrameRate
    /// Seconds the finished writing stays on screen after the last stroke.
    public var hold: Double
    /// Start each clip with everything written earlier on the same board already visible.
    public var includeEarlier: Bool

    public init(
        format: ExportFormat = .prores4444, alpha: AlphaStyle = .straight, shortSide: Int = 2160,
        frameRate: FrameRate = .f60, hold: Double = 3, includeEarlier: Bool = false
    ) {
        self.format = format
        self.alpha = alpha
        self.shortSide = shortSide
        self.frameRate = frameRate
        self.hold = hold
        self.includeEarlier = includeEarlier
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = try c.decode(ExportFormat.self, forKey: .format)
        alpha = try c.decode(AlphaStyle.self, forKey: .alpha)
        // Movies need an even number of pixels.
        shortSide = try c.decode(Int.self, forKey: .shortSide).clamped(to: Limits.shortSide) / 2 * 2
        frameRate = try c.decode(FrameRate.self, forKey: .frameRate)
        hold = try c.decode(Double.self, forKey: .hold).clamped(to: Limits.hold, or: 3)
        includeEarlier = try c.decode(Bool.self, forKey: .includeEarlier)
    }

    public func pixelSize(for aspect: CanvasAspect) -> (width: Int, height: Int) {
        let scale = Float(shortSide) / 1080
        return (Int((aspect.size.x * scale).rounded()), Int((aspect.size.y * scale).rounded()))
    }
}

public enum Backdrop: String, Codable, CaseIterable, Identifiable {
    case slate, black, board, paper, white

    public var id: String { rawValue }

    public var color: InkColor {
        switch self {
        case .slate: InkColor(hex: 0x1D2126)
        case .black: InkColor(hex: 0x000000)
        case .board: InkColor(hex: 0x17352B)
        case .paper: InkColor(hex: 0xF7F5EF)
        case .white: InkColor(hex: 0xFFFFFF)
        }
    }
}

public enum Guides: String, Codable, CaseIterable, Identifiable {
    case none, dots, lines, grid
    /// Fine squares with stronger lines every few squares.
    case graph
    case isometric

    public var id: String { rawValue }
}

/// Remembers what was last written to disk for a clip.
public struct ExportRecord: Codable, Equatable {
    public var fingerprint: String
    public var fileName: String

    public init(fingerprint: String, fileName: String) {
        self.fingerprint = fingerprint
        self.fileName = fileName
    }
}

public enum ProjectError: LocalizedError {
    case madeByNewerVersion
    case damaged

    public var errorDescription: String? {
        switch self {
        case .madeByNewerVersion: "This file was made with a newer version of Foolscap."
        case .damaged: "This file is damaged and can't be opened."
        }
    }
}

public struct Project: Codable, Equatable {
    /// What this version can read. Files are marked with the oldest version that can open them.
    public static let currentVersion = 6
    private var neededVersion: Int { paper == .custom ? 6 : pictures.isEmpty ? 4 : 5 }

    public private(set) var version: Int
    public var kind: ProjectKind
    public var aspect: CanvasAspect
    public var boards: [Board]
    /// Underneath the ink, the first one lowest. Only in sketches.
    public var pictures: [PlacedPicture] { didSet { version = neededVersion } }
    public var pacing: Pacing
    public var export: ExportSettings
    public var backdrop: Backdrop
    /// Takes over from `backdrop` when set.
    public var customBackdrop: InkColor?
    public var guides: Guides
    public var guideSpacing: Float
    /// 1 = normal visibility.
    public var guideStrength: Float
    /// Only used by sketches.
    public var paper: Paper { didSet { version = neededVersion } }
    /// Size of `custom` pages in canvas units. Kept while another paper is in use, so that you can go back.
    public private(set) var customPage: SIMD2<Float>?
    /// Width of the `strip` paper in canvas units.
    public var stripWidth: Float
    /// Pages the sketch has at least, so that blank ones count too. See `pages`.
    public var pageCount: Int
    public var pdf: PDFSettings
    public var nextClipNumber: Int
    /// Where clips are written. Fixed at the first export so an editor's links stay valid.
    public var exportFolder: String?
    public var exports: [UUID: ExportRecord]

    public init(kind: ProjectKind = .clips) {
        version = 4
        self.kind = kind
        pictures = []
        aspect = .wide
        boards = [Board(clips: [Clip(name: kind == .clips ? "Clip 1" : "Sketch")])]
        pacing = Pacing()
        export = ExportSettings()
        backdrop = .slate
        guides = .dots
        guideSpacing = 60
        guideStrength = 1
        paper = .endless
        stripWidth = Self.stripWidths.standard
        pageCount = 1
        pdf = PDFSettings()
        nextClipNumber = 2
        exports = [:]
    }

    public static let stripWidths = (range: Float(600)...Float(4000), standard: Float(1600))

    /// Settings added after the first version fall back to their defaults, so older files open unchanged.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let written = try c.decode(Int.self, forKey: .version)
        guard written <= Self.currentVersion else { throw ProjectError.madeByNewerVersion }
        pictures = try c.decodeIfPresent([PlacedPicture].self, forKey: .pictures) ?? []
        version = 4
        kind = try c.decodeIfPresent(ProjectKind.self, forKey: .kind) ?? .clips
        aspect = try c.decode(CanvasAspect.self, forKey: .aspect)
        boards = try c.decode([Board].self, forKey: .boards)
        pacing = try c.decode(Pacing.self, forKey: .pacing)
        export = try c.decode(ExportSettings.self, forKey: .export)
        backdrop = try c.decode(Backdrop.self, forKey: .backdrop)
        customBackdrop = try c.decodeIfPresent(InkColor.self, forKey: .customBackdrop)
        guides = try c.decode(Guides.self, forKey: .guides)
        guideSpacing = try c.decode(Float.self, forKey: .guideSpacing).clamped(to: Limits.guideSpacing, or: 60)
        guideStrength = try (c.decodeIfPresent(Float.self, forKey: .guideStrength) ?? 1).clamped(to: 0...10, or: 1)
        let paper = try c.decodeIfPresent(Paper.self, forKey: .paper) ?? .endless
        customPage = try c.decodeIfPresent(SIMD2<Float>.self, forKey: .customPage).flatMap(Self.pageWithinLimits)
        self.paper = paper == .custom && customPage == nil ? .a4 : paper
        let width = try c.decodeIfPresent(Float.self, forKey: .stripWidth) ?? Self.stripWidths.standard
        stripWidth = width.clamped(to: Self.stripWidths.range, or: Self.stripWidths.standard)
        pageCount = try (c.decodeIfPresent(Int.self, forKey: .pageCount) ?? 1).clamped(to: Limits.pages)
        pdf = try c.decodeIfPresent(PDFSettings.self, forKey: .pdf) ?? PDFSettings()
        nextClipNumber = try c.decode(Int.self, forKey: .nextClipNumber).clamped(to: Limits.clipNumber)
        exportFolder = try c.decodeIfPresent(String.self, forKey: .exportFolder)
        exports = try c.decodeIfPresent([UUID: ExportRecord].self, forKey: .exports) ?? [:]
        version = neededVersion
        guard !clips.isEmpty else { throw ProjectError.damaged }
    }

    /// Takes over every setting, but none of the ink, clips or exported files.
    public mutating func adoptSettings(of other: Project) {
        aspect = other.aspect
        pacing = other.pacing
        export = other.export
        backdrop = other.backdrop
        customBackdrop = other.customBackdrop
        guides = other.guides
        guideSpacing = other.guideSpacing
        guideStrength = other.guideStrength
        customPage = other.customPage
        paper = other.paper
        stripWidth = other.stripWidth
        pdf = other.pdf
    }

    /// Files travel, folders don't. If the clips went into the home folder of somebody who has none on this Mac,
    /// they need another place. A folder on a disk that isn't plugged in is kept: it will be back.
    public mutating func forgetForeignFolder(home: String = NSHomeDirectory()) {
        guard let folder = exportFolder else { return }
        let owner = (folder as NSString).pathComponents.prefix(3), own = (home as NSString).pathComponents.prefix(3)
        guard owner.count == 3, owner[1] == "Users", owner[2] != "Shared", owner != own, !FileManager.default.fileExists(atPath: folder) else { return }
        exportFolder = nil
        exports = [:]
    }

    /// Width of the sheet, or nil if it is endless sideways too.
    public var sheetWidth: Float? { paper == .strip ? stripWidth : pageSize?.x }

    /// Size of a page in canvas units, or nil if there are no pages.
    public var pageSize: SIMD2<Float>? { paper == .custom ? customPage : paper.standardSize }

    /// Gives the sketch pages of any size.
    public mutating func usePages(of size: SIMD2<Float>) {
        guard let size = Self.pageWithinLimits(size) else { return }
        customPage = size
        paper = .custom
    }

    private static func pageWithinLimits(_ size: SIMD2<Float>) -> SIMD2<Float>? {
        guard size.x.isFinite, size.y.isFinite, size.x > 0, size.y > 0 else { return nil }
        return SIMD2(size.x.clamped(to: Limits.pageSide), size.y.clamped(to: Limits.pageSide))
    }

    /// Changes the backdrop. In a sketch it is the paper itself, so black and white ink that would
    /// disappear against the new one trades places. In a video it is only there to write on, and the
    /// ink stays exactly as it is.
    /// - Parameter colors: the inks in use. Their black or white is preferred over the standard one.
    public mutating func setBackdrop(_ backdrop: Backdrop, custom: InkColor?, colors: [InkColor] = []) {
        self.backdrop = backdrop
        customBackdrop = custom
        guard kind == .sketch else { return }
        let paper = backdropColor, replacement = InkColor.neutral(on: paper, from: colors)
        for b in boards.indices {
            for c in boards[b].clips.indices where boards[b].clips[c].strokes.contains(where: { $0.color.isLost(on: paper) }) {
                boards[b].clips[c].strokes = boards[b].clips[c].strokes.map { $0.color.isLost(on: paper) ? $0.recolored(replacement) : $0 }
            }
        }
    }

    /// Whether the strokes are all that is different: every setting, picture and clip is the same.
    public func differsOnlyInInk(from other: Project) -> Bool {
        func bare(_ project: Project) -> [Board] {
            project.boards.map { Board(id: $0.id, clips: $0.clips.map { Clip(id: $0.id, name: $0.name, fixedDuration: $0.fixedDuration) }) }
        }
        var same = self
        same.boards = other.boards
        return same == other && bare(self) == bare(other)
    }

    public var backdropColor: InkColor { customBackdrop ?? backdrop.color }
    public var hasDarkBackdrop: Bool { backdropColor.brightness < 0.5 }

    /// The visible frame of a clip project. Sketches have none.
    public var frame: SIMD2<Float>? { kind == .clips ? aspect.size : nil }

    /// The space that ink and pictures take up, or null if there are none.
    public var contentBounds: CGRect { pictures.reduce(clips.flatMap(\.strokes).reduce(CGRect.null) { $0.union($1.bounds) }) { $0.union($1.frame) } }

    // MARK: Lookup

    public var clips: [Clip] { boards.flatMap(\.clips) }

    public struct ClipPath: Equatable {
        public var board: Int
        public var clip: Int
    }

    public func path(of clipID: UUID) -> ClipPath? {
        for (b, board) in boards.enumerated() {
            if let c = board.clips.firstIndex(where: { $0.id == clipID }) { return ClipPath(board: b, clip: c) }
        }
        return nil
    }

    public func clip(_ id: UUID) -> Clip? {
        path(of: id).map { boards[$0.board].clips[$0.clip] }
    }

    public func board(containing clipID: UUID) -> Board? {
        path(of: clipID).map { boards[$0.board] }
    }

    /// Everything written on the same board before this clip starts.
    public func strokesBefore(_ clipID: UUID) -> [Stroke] {
        guard let path = path(of: clipID) else { return [] }
        return boards[path.board].clips[..<path.clip].flatMap(\.strokes)
    }

    public mutating func updateClip(_ id: UUID, _ body: (inout Clip) -> Void) {
        guard let path = path(of: id) else { return }
        body(&boards[path.board].clips[path.clip])
    }

    // MARK: Structure

    public mutating func takeClipName() -> String {
        defer { nextClipNumber += 1 }
        return "Clip \(nextClipNumber)"
    }

    /// Adds an empty clip right after `clipID` on the same board. Returns the new clip's id.
    public mutating func addClip(after clipID: UUID, strokes: [Stroke] = []) -> UUID? {
        guard let path = path(of: clipID) else { return nil }
        let clip = Clip(name: takeClipName(), strokes: strokes)
        boards[path.board].clips.insert(clip, at: path.clip + 1)
        return clip.id
    }

    public mutating func addBoard(after clipID: UUID) -> UUID? {
        guard let path = path(of: clipID) else { return nil }
        let clip = Clip(name: takeClipName())
        boards.insert(Board(clips: [clip]), at: path.board + 1)
        return clip.id
    }

    /// Removes a clip, and its board if that leaves the board empty. Returns the clip to show next.
    public mutating func removeClip(_ id: UUID) -> UUID? {
        guard let path = path(of: id) else { return nil }
        let flat = clips.map(\.id)
        let index = flat.firstIndex(of: id) ?? 0
        boards[path.board].clips.remove(at: path.clip)
        if boards[path.board].clips.isEmpty { boards.remove(at: path.board) }
        if boards.isEmpty {
            let clip = Clip(name: takeClipName())
            boards = [Board(clips: [clip])]
            return clip.id
        }
        let remaining = clips.map(\.id)
        return remaining[max(0, min(index - 1, remaining.count - 1))]
    }

    /// Moves everything from stroke `index` on into a new clip. Fixed ink stays, because it is there from
    /// the start. Returns the new clip's id.
    public mutating func splitClip(_ id: UUID, at index: Int) -> UUID? {
        guard let path = path(of: id) else { return nil }
        let strokes = boards[path.board].clips[path.clip].strokes
        guard index > 0, index < strokes.count else { return nil }
        let later = strokes[index...].filter { !$0.isFixed }
        guard !later.isEmpty else { return nil }
        boards[path.board].clips[path.clip].strokes = strokes[..<index] + strokes[index...].filter(\.isFixed)
        // A hand-set length described the whole clip, so neither half can keep it.
        boards[path.board].clips[path.clip].fixedDuration = nil
        return addClip(after: id, strokes: later)
    }

    /// Appends this clip to the one before it on the same board. Returns the merged clip's id.
    public mutating func mergeWithPrevious(_ id: UUID) -> UUID? {
        guard let path = path(of: id), path.clip > 0 else { return nil }
        let clip = boards[path.board].clips.remove(at: path.clip)
        boards[path.board].clips[path.clip - 1].strokes += clip.strokes
        boards[path.board].clips[path.clip - 1].fixedDuration = nil
        return boards[path.board].clips[path.clip - 1].id
    }

    public mutating func moveClip(_ id: UUID, by delta: Int) {
        guard let path = path(of: id) else { return }
        let target = path.clip + delta
        guard boards[path.board].clips.indices.contains(target) else { return }
        boards[path.board].clips.swapAt(path.clip, target)
    }

    // MARK: Strokes

    /// Swaps strokes for edited copies, keeping their place in the drawing order.
    public mutating func replaceStrokes(_ ids: Set<UUID>, _ edit: (Stroke) -> Stroke) -> [UUID: UUID] {
        var renamed: [UUID: UUID] = [:]
        for b in boards.indices {
            for c in boards[b].clips.indices {
                for s in boards[b].clips[c].strokes.indices where ids.contains(boards[b].clips[c].strokes[s].id) {
                    let old = boards[b].clips[c].strokes[s]
                    let new = edit(old)
                    renamed[old.id] = new.id
                    boards[b].clips[c].strokes[s] = new
                }
            }
        }
        return renamed
    }

    /// Pulls the given strokes out of every clip on a board and returns them in drawing order.
    public mutating func extractStrokes(_ ids: Set<UUID>) -> [Stroke] {
        var taken: [Stroke] = []
        for b in boards.indices {
            for c in boards[b].clips.indices {
                taken += boards[b].clips[c].strokes.filter { ids.contains($0.id) }
                boards[b].clips[c].strokes.removeAll { ids.contains($0.id) }
            }
        }
        return taken
    }

    public enum OrderMove { case first, earlier, later, last }

    /// Changes when the selected strokes draw themselves, relative to the rest of their clip.
    public mutating func reorderStrokes(_ ids: Set<UUID>, _ move: OrderMove) {
        for b in boards.indices {
            for c in boards[b].clips.indices {
                let strokes = boards[b].clips[c].strokes
                let picked = strokes.filter { ids.contains($0.id) }
                guard !picked.isEmpty, picked.count < strokes.count else { continue }
                let rest = strokes.filter { !ids.contains($0.id) }
                let firstPicked = strokes.firstIndex { ids.contains($0.id) }!
                let restBefore = strokes[..<firstPicked].count
                let target: Int
                switch move {
                case .first: target = 0
                case .earlier: target = max(0, restBefore - 1)
                case .later: target = min(rest.count, restBefore + 1)
                case .last: target = rest.count
                }
                boards[b].clips[c].strokes = Array(rest[..<target]) + picked + Array(rest[target...])
            }
        }
    }
}
