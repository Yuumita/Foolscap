import AppKit

let app = NSApplication.shared
_ = DocumentController()  // The first one becomes the shared one.
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
