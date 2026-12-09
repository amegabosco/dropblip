import AppKit

/// Draws PopClip icon specifiers: `symbol:flame`, `circle filled T`, `icon.png`, `svg:<svg …>`, `data:…`.
/// Returns nil when the action should show its title as text instead.
enum IconRenderer {
    static let size = NSSize(width: 20, height: 20)
    private static var cache: [String: NSImage] = [:]

    static let flagModifiers: Set<String> = ["square", "circle", "search", "strike", "filled", "monospaced",
                                             "flip-x", "flip-y", "preserve-color", "preserve-aspect"]
    static let valueModifiers: Set<String> = ["move-x", "move-y", "scale", "rotate"]

    struct Spec {
        var modifiers: [String: String] = [:]
        var base: String
        func flag(_ name: String) -> Bool { modifiers[name].map { $0 != "0" } ?? false }
        func number(_ name: String) -> CGFloat? { modifiers[name].flatMap { Double($0) }.map { CGFloat($0) } }
    }

    static func parse(_ spec: String) -> Spec {
        var rest = Substring(spec.trimmingCharacters(in: .whitespaces))
        var mods: [String: String] = [:]
        while let space = rest.firstIndex(of: " ") {
            let word = String(rest[..<space])
            let parts = word.split(separator: "=", maxSplits: 1).map(String.init)
            let key = parts[0].lowercased()
            if flagModifiers.contains(key) {
                mods[key] = parts.count > 1 ? parts[1] : "1"
            } else if valueModifiers.contains(key), parts.count > 1 {
                mods[key] = parts[1]
            } else {
                break
            }
            rest = rest[rest.index(after: space)...].drop(while: { $0 == " " })
        }
        return Spec(modifiers: mods, base: String(rest))
    }

    static func image(for specString: String?, packageURL: URL?) -> NSImage? {
        guard let specString, !specString.isEmpty else { return nil }
        let key = (packageURL?.path ?? "") + "|" + specString
        if let cached = cache[key] { return cached }
        let spec = parse(specString)
        guard let loaded = baseImage(spec, packageURL: packageURL) else { return nil }
        let image = compose(loaded.0, spec: spec, isColor: loaded.1)
        cache[key] = image
        return image
    }

    /// Loads the base image. The Bool says whether it's a color image (emoji or preserve-color).
    private static func baseImage(_ spec: Spec, packageURL: URL?) -> (NSImage, Bool)? {
        let base = spec.base
        let lower = base.lowercased()
        if lower.hasPrefix("symbol:") {
            guard let img = NSImage(systemSymbolName: String(base.dropFirst(7)), accessibilityDescription: nil) else { return nil }
            return (img.withSymbolConfiguration(.init(pointSize: 15, weight: .medium)) ?? img, false)
        }
        if lower.hasPrefix("iconify:") {
            return nil // Fetched from the Iconify API in milestone 3; the title shows meanwhile.
        }
        if lower.hasPrefix("svg:") {
            return NSImage(data: Data(base.dropFirst(4).utf8)).map { ($0, spec.flag("preserve-color")) }
        }
        if lower.hasPrefix("data:"), let data = decodeDataURL(base) {
            return NSImage(data: data).map { ($0, spec.flag("preserve-color")) }
        }
        var fileName: String?
        if lower.hasPrefix("file:") { fileName = String(base.dropFirst(5)) }
        else if lower.hasSuffix(".png") || lower.hasSuffix(".svg") { fileName = base }
        if let fileName {
            guard let pkg = packageURL else { return nil }
            return NSImage(contentsOf: pkg.appendingPathComponent(fileName)).map { ($0, spec.flag("preserve-color")) }
        }
        var text = base
        if lower.hasPrefix("text:") { text = String(base.dropFirst(5)) }
        guard !text.isEmpty, text.count <= 3 else { return nil }
        let isEmoji = text.count == 1 && (text.unicodeScalars.first?.properties.isEmojiPresentation ?? false) && spec.modifiers.isEmpty
        return (textImage(text, monospaced: spec.flag("monospaced")), isEmoji)
    }

    private static func textImage(_ text: String, monospaced: Bool) -> NSImage {
        let canvas = NSSize(width: 40, height: 40)
        return NSImage(size: canvas, flipped: false) { rect in
            var fontSize: CGFloat = 30
            if text.count == 2 { fontSize *= 0.8 } else if text.count == 3 { fontSize *= 0.6 }
            let font = monospaced ? NSFont.monospacedSystemFont(ofSize: fontSize, weight: .semibold)
                                  : NSFont.systemFont(ofSize: fontSize, weight: .semibold)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
            let s = NSAttributedString(string: text, attributes: attrs)
            let b = s.size()
            s.draw(at: NSPoint(x: rect.midX - b.width / 2, y: rect.midY - b.height / 2))
            return true
        }
    }

    /// Applies enclosure, strike and geometry modifiers on a fixed canvas.
    private static func compose(_ base: NSImage, spec: Spec, isColor: Bool) -> NSImage {
        let canvas = NSSize(width: 40, height: 40)
        let image = NSImage(size: canvas, flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let enclosed = spec.flag("square") || spec.flag("circle") || spec.flag("search")
            let filled = spec.flag("filled")
            let inset: CGFloat = enclosed ? 10 : 2
            var glyphRect = rect.insetBy(dx: inset, dy: inset)
            if spec.flag("preserve-aspect"), base.size.width > 0, base.size.height > 0 {
                let ratio = base.size.width / base.size.height
                if ratio > 1 { glyphRect = glyphRect.insetBy(dx: 0, dy: (glyphRect.height - glyphRect.width / ratio) / 2) }
                else { glyphRect = glyphRect.insetBy(dx: (glyphRect.width - glyphRect.height * ratio) / 2, dy: 0) }
            }

            ctx.saveGState()
            ctx.translateBy(x: rect.midX, y: rect.midY)
            if let scale = spec.number("scale") { ctx.scaleBy(x: scale / 100, y: scale / 100) }
            if let deg = spec.number("rotate") { ctx.rotate(by: deg * .pi / 180) }
            if spec.flag("flip-x") { ctx.scaleBy(x: -1, y: 1) }
            if spec.flag("flip-y") { ctx.scaleBy(x: 1, y: -1) }
            let dx = (spec.number("move-x") ?? 0) / 100 * rect.width
            let dy = (spec.number("move-y") ?? 0) / 100 * rect.height
            ctx.translateBy(x: -rect.midX + dx, y: -rect.midY + dy)
            base.draw(in: glyphRect, from: .zero, operation: filled && enclosed ? .destinationOut : .sourceOver, fraction: 1)
            ctx.restoreGState()

            if enclosed {
                NSColor.black.set()
                let shapeRect = rect.insetBy(dx: 3, dy: 3)
                let path: NSBezierPath
                if spec.flag("circle") || spec.flag("search") {
                    path = NSBezierPath(ovalIn: spec.flag("search") ? shapeRect.insetBy(dx: 3, dy: 3).offsetBy(dx: -2, dy: 2) : shapeRect)
                } else {
                    path = NSBezierPath(roundedRect: shapeRect, xRadius: 7, yRadius: 7)
                }
                path.lineWidth = 3
                if filled {
                    // Fill behind the glyph, then knock the glyph out of it.
                    ctx.setBlendMode(.destinationOver)
                    path.fill()
                    ctx.setBlendMode(.normal)
                } else {
                    path.stroke()
                }
                if spec.flag("search") {
                    let handle = NSBezierPath()
                    handle.move(to: NSPoint(x: rect.maxX - 13, y: rect.minY + 13))
                    handle.line(to: NSPoint(x: rect.maxX - 4, y: rect.minY + 4))
                    handle.lineWidth = 4
                    handle.lineCapStyle = .round
                    handle.stroke()
                }
            }
            if spec.flag("strike") {
                NSColor.black.set()
                let line = NSBezierPath()
                line.move(to: NSPoint(x: rect.minX + 5, y: rect.maxY - 5))
                line.line(to: NSPoint(x: rect.maxX - 5, y: rect.minY + 5))
                line.lineWidth = 3
                line.lineCapStyle = .round
                line.stroke()
            }
            return true
        }
        image.isTemplate = !isColor
        image.size = size
        return image
    }

    private static func decodeDataURL(_ s: String) -> Data? {
        guard let comma = s.firstIndex(of: ",") else { return nil }
        let meta = s[s.index(s.startIndex, offsetBy: 5)..<comma]
        let payload = String(s[s.index(after: comma)...])
        if meta.hasSuffix(";base64") { return Data(base64Encoded: payload) }
        return payload.removingPercentEncoding.map { Data($0.utf8) }
    }
}
