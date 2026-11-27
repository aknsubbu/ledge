import AppKit

let app = NSApplication.shared
let delegate = P1App(options: Options.parse(CommandLine.arguments))
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
