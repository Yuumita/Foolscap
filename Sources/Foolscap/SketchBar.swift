import FoolscapCore
import SwiftUI

/// Under a sketch, where a video project has its timeline.
struct SketchBar: View {
    let model: EditorModel
    @ObservedObject var info: ViewInfo

    init(model: EditorModel) {
        self.model = model
        info = model.viewInfo
    }

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 0) {
                IconButton(symbol: "minus.magnifyingglass", help: "Zoom out (⌘-)", size: 28) { model.window?.canvas.zoomBy(0.8) }
                ZoomMenu(model: model)
                IconButton(symbol: "plus.magnifyingglass", help: "Zoom in (⌘+)", size: 28) { model.window?.canvas.zoomBy(1.25) }
            }
            IconButton(symbol: "arrow.up.left.and.arrow.down.right", help: (model.isPaged ? "Fit the page" : "Fit to the screen") + Preferences.shared.keyHint(.fit), size: 28) {
                model.window?.canvas.zoomToFit()
            }
            Divider().frame(height: 18)
            IconButton(symbol: "arrow.up.to.line", help: "Go to the start (Home)", size: 28) { model.window?.canvas.goToStart() }
            IconButton(symbol: "arrow.down.to.line", help: "Go to the end (End)", size: 28) { model.window?.canvas.goToEnd() }
            if info.page != nil {
                Divider().frame(height: 18)
                PageControls(model: model)
                FlipToggle()
            }
            if info.isLost {
                Button("Back to your ink") { model.window?.canvas.goToNearestInk() }.buttonStyle(QuietButtonStyle())
            }
            Spacer(minLength: 0)
            Button { model.choosePictures() } label: { Label("Picture or PDF", systemImage: "photo.badge.plus") }
                .buttonStyle(QuietButtonStyle())
                .help("Add a picture or PDF to write on (⇧⌘I). You can also drop it on the canvas or paste it.")
            Button("Export PDF…") { model.exportPDF() }
                .buttonStyle(QuietButtonStyle(prominent: true))
                .help("Save this sketch as a PDF (⌘E)")
        }
        .padding(.horizontal, 12)
        .frame(height: 46)
    }
}

/// Shows the zoom and offers the useful ones.
struct ZoomMenu: View {
    let model: EditorModel
    @ObservedObject private var info: ViewInfo

    init(model: EditorModel) {
        self.model = model
        info = model.viewInfo
    }

    private var label: String { !model.isSketch && info.fit != nil ? "Fit" : "\(info.percent)%" }

    var body: some View {
        Menu {
            if model.isSketch {
                fit(.width, "Fit Width")
                if model.isPaged { fit(.page, "Fit Page") }
                fit(.everything, "Fit Everything")
            } else {
                fit(.page, "Fit Frame")
            }
            Divider()
            ForEach(model.isSketch ? [25, 50, 75, 100, 150, 200, 400] : [150, 200, 300, 400], id: \.self) { percent in
                Button("\(percent)%") { model.window?.canvas.setZoom(CGFloat(percent) / 100) }
            }
        } label: {
            Text(label).font(Theme.digits).foregroundStyle(Theme.text).frame(width: 46, height: 28).contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .help("Zoom: fit the width, the page or everything")
        .accessibilityLabel("Zoom, \(label)")
    }

    private func fit(_ fit: CanvasView.Fit, _ title: String) -> some View {
        Toggle(title, isOn: Binding(get: { info.fit == fit }, set: { _ in model.window?.canvas.zoom(to: fit) }))
    }
}

/// Leafs through the pages. The number opens everything else that can be done with a page.
struct PageControls: View {
    let model: EditorModel
    @ObservedObject private var info: ViewInfo

    init(model: EditorModel) {
        self.model = model
        info = model.viewInfo
    }

    var body: some View {
        let page = info.page ?? 1
        HStack(spacing: 0) {
            IconButton(symbol: "chevron.left", help: "Previous page (Page Up)", size: 28) { model.window?.canvas.stepPage(-1) }
                .disabled(page <= 1)
            Menu {
                PageActions(model: model, index: page - 1, count: info.pageCount)
            } label: {
                Text(page > info.pageCount ? "New page" : "\(page) of \(info.pageCount)")
                    .font(Theme.digits).foregroundStyle(Theme.text)
                    .padding(.horizontal, 4).frame(minWidth: 62).frame(height: 28).contentShape(.rect)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Insert, move, copy or delete pages")
            .accessibilityLabel(page > info.pageCount ? "New page" : "Page \(page) of \(info.pageCount)")
            IconButton(symbol: "chevron.right", help: "Next page (Page Down)", size: 28) { model.window?.canvas.stepPage(1) }
                .disabled(page > info.pageCount)
        }
    }
}

private struct FlipToggle: View {
    @ObservedObject private var preferences = Preferences.shared

    var body: some View {
        IconChoice(title: "Pages", options: [
            (false, "rectangle.split.1x2", "Scroll through the pages"),
            (true, "book.pages", "One page at a time"),
        ], current: preferences.flipsPages) { preferences.flipsPages = $0 }
    }
}

/// The few things worth having at hand when everything else is hidden. Stays faint until you go near it.
struct FocusBar: View {
    @ObservedObject var model: EditorModel
    @ObservedObject private var transport: Transport
    @State private var hovering = false

    init(model: EditorModel) {
        self.model = model
        transport = model.transport
    }

    var body: some View {
        // In a narrow window the colours give way first.
        ViewThatFits(in: .horizontal) {
            bar(colours: true)
            bar(colours: false)
        }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .onHover { hovering = $0 }
    }

    private func bar(colours: Bool) -> some View {
        HStack(spacing: 6) {
            HStack(spacing: 0) {
                tool(.pen, "pencil.tip", "Pen" + Preferences.shared.keyHint(.pen))
                tool(.highlighter, "highlighter", "Highlighter" + Preferences.shared.keyHint(.highlighter))
                ShapeButton(kind: model.shape, help: model.shape.title, isOn: model.tool == .shape, size: 26) { model.tool = .shape }
                tool(.eraser, "eraser", "Eraser" + Preferences.shared.keyHint(.eraser))
                tool(.select, "lasso", "Select" + Preferences.shared.keyHint(.select))
            }
            if colours {
                line
                HStack(spacing: 0) {
                    ForEach(Array(Preferences.shared.palette.enumerated()), id: \.offset) { i, color in
                        Button { model.pick(color) } label: {
                            Circle().fill(Color(color)).frame(width: 12, height: 12)
                                .overlay(Circle().strokeBorder(Theme.outline))
                                .padding(2.5)
                                .overlay(Circle().strokeBorder(model.color == color ? Theme.accent : .clear, lineWidth: 1.5))
                                .frame(width: 20, height: 26).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .help("\(Preferences.shared.name(ofColor: i)) (\(i + 1))")
                        .accessibilityLabel(Preferences.shared.name(ofColor: i))
                    }
                }
            }
            line
            if model.isPaged {
                PageControls(model: model)
            } else if !model.isSketch {
                IconButton(symbol: transport.isPlaying ? "pause.fill" : "play.fill", help: "Play this clip (Space)", size: 26) { model.togglePlay() }
                    .disabled(model.activeClip.strokes.isEmpty)
                Text(model.activeClip.name).font(Theme.label).foregroundStyle(Theme.secondary).lineLimit(1).frame(maxWidth: 110)
            }
            ZoomMenu(model: model)
            IconButton(symbol: "arrow.down.right.and.arrow.up.left", help: "Bring everything back (Tab)", size: 26) { model.isFocused = false }
        }
        .opacity(hovering ? 1 : 0.6)
        .padding(.horizontal, 6)
        .frame(height: 36)
        .background(Theme.panel, in: .rect(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Theme.hairline))
        .fixedSize()
    }

    private var line: some View { Rectangle().fill(Theme.hairline).frame(width: 1, height: 18) }

    private func tool(_ tool: Tool, _ symbol: String, _ help: String) -> some View {
        IconButton(symbol: symbol, help: help, isOn: model.tool == tool, size: 26) { model.tool = tool }
    }
}

/// How the PDF comes out. Shown in the save panel and in the settings panel.
struct PDFOptions: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.isSketch && !model.isPaged {
                Row("Pages") {
                    Picker("", selection: model.binding(\.pdf.pages, "Change PDF Pages")) {
                        Text("One long page").tag(PDFSettings.Pages.single)
                        Text("A4 pages").tag(PDFSettings.Pages.a4)
                        Text("Letter pages").tag(PDFSettings.Pages.letter)
                    }
                }
                .help("Page breaks fall between lines of writing wherever possible")
            }
            Row("Background") {
                Picker("", selection: model.binding(\.pdf.background, "Change PDF Paper")) {
                    Text("As on screen").tag(PDFSettings.Background.screen)
                    Text("White").tag(PDFSettings.Background.white)
                }
            }
            .help("On white, white ink turns black and pale colours get deeper")
            Toggle("Include guides", isOn: model.binding(\.pdf.includesGuides, "Change PDF Guides"))
        }
        .font(Theme.label)
        .controlSize(.small)
    }
}
