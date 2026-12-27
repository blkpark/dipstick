import AppKit

/// The vendors' own logos, read from their apps on this Mac. Nothing is bundled:
/// the marks are theirs to distribute, and an app that is not installed simply
/// falls back to a symbol.
enum Logos {
    private static let apps: [(prefix: String, ids: [String], glyph: String)] = [
        ("Claude", ["com.anthropic.claudefordesktop"], "TrayIconTemplate@3x.png"),
        ("Codex", ["com.openai.codex", "com.openai.chat"], "chatgptTemplate@2x.png"),
        ("Antigravity", ["com.google.antigravity", "com.google.antigravity-ide"], "trayTemplate@2x.png"),
        ("ZCode", ["dev.zcode.app"], ""),
        ("OpenCode", ["ai.opencode.desktop"], ""),
    ]
    private static var icons: [String: NSImage?] = [:], glyphs: [String: NSImage?] = [:]

    private static func resources(_ sub: String) -> (app: URL, glyph: String)? {
        guard let a = apps.first(where: { sub.hasPrefix($0.prefix) }) else { return nil }
        return a.ids.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first.map { ($0, a.glyph) }
    }

    /// The app's icon, in colour, for the panel.
    static func icon(_ sub: String) -> NSImage? {
        if let known = icons[sub] { return known }
        let image = resources(sub).map { NSWorkspace.shared.icon(forFile: $0.app.path) }
        icons[sub] = .some(image)
        return image
    }

    /// The one-colour mark the app itself puts in the menu bar, cropped to its ink.
    static func glyph(_ sub: String) -> NSImage? {
        if let known = glyphs[sub] { return known }
        var image: NSImage?
        if let (app, name) = resources(sub), !name.isEmpty {
            let dir = app.appendingPathComponent("Contents/Resources")
            let data = (try? Data(contentsOf: dir.appendingPathComponent(name)))
                ?? asar(dir.appendingPathComponent("app.asar"), name)
            image = data.flatMap(NSBitmapImageRep.init(data:)).flatMap(cropped)
        }
        glyphs[sub] = .some(image)
        return image
    }

    /// One top-level file out of an Electron archive: a JSON index, then the bytes.
    private static func asar(_ url: URL, _ name: String) -> Data? {
        guard let f = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? f.close() }
        guard let head = try? f.read(upToCount: 16), head.count == 16 else { return nil }
        func word(_ i: Int) -> Int { (0..<4).reduce(0) { $0 | Int(head[i * 4 + $1]) << ($1 * 8) } }
        guard word(3) < 64 << 20, let json = try? f.read(upToCount: word(3)),
              let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let entry = (root["files"] as? [String: Any])?[name] as? [String: Any],
              let size = entry["size"] as? Int, size < 1 << 20,
              let offset = (entry["offset"] as? String).flatMap(UInt64.init),
              (try? f.seek(toOffset: UInt64(8 + word(1)) + offset)) != nil else { return nil }
        return try? f.read(upToCount: size)
    }

    private static func cropped(_ rep: NSBitmapImageRep) -> NSImage? {
        var x0 = rep.pixelsWide, x1 = -1, y0 = rep.pixelsHigh, y1 = -1
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.1 {
                x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
            }
        }
        guard x1 >= x0, let part = rep.cgImage?.cropping(to: CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1))
        else { return nil }
        return NSImage(cgImage: part, size: NSSize(width: part.width, height: part.height))
    }
}

extension NSImage {
    /// Fits the shape into `box` in one colour.
    func drawInk(_ ink: NSColor, in box: NSRect) {
        let k = min(box.width / size.width, box.height / size.height)
        let w = size.width * k, h = size.height * k
        let tinted = NSImage(size: size, flipped: false) { r in
            self.draw(in: r)
            ink.withAlphaComponent(1).set()      // thin strokes wash out at the label's 85%
            r.fill(using: .sourceAtop)
            return true
        }
        tinted.draw(in: NSRect(x: box.midX - w / 2, y: box.midY - h / 2, width: w, height: h))
    }
}
