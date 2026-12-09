import AppKit

// Scripts that exit before reading stdin must not crash us with SIGPIPE.
signal(SIGPIPE, SIG_IGN)

let application = NSApplication.shared
let appDelegate = AppDelegate()
application.delegate = appDelegate
// Menu bar only: no Dock icon, never steals focus by launching.
application.setActivationPolicy(.accessory)
application.run()
