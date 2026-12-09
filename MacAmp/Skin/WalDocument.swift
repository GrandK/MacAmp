import AppKit
import CoreGraphics
import Foundation
import ImageIO

/// The XML tree of a Winamp 3/5 skin, and how its elements become `ModernItem`s.
final class WalDocument: NSObject, XMLParserDelegate {
    var name = ""
    var attrs: [String: String] = [:]
    var children: [WalDocument] = []
    private var stack: [WalDocument] = []

    /// Winamp skin XML is often a fragment: several roots in one file, which XMLParser rejects.
    static func parse(_ url: URL) -> WalDocument? {
        let text: String
        if let utf = try? String(contentsOf: url, encoding: .utf8) {
            text = utf
        } else if let latin = try? String(contentsOf: url, encoding: .isoLatin1) {
            text = latin
        } else {
            return nil
        }
        var body = text
        if let range = body.range(of: #"<\?xml[^>]*\?>"#, options: .regularExpression) {
            body.removeSubrange(range)
        }
        let parser = XMLParser(data: Data(("<walfragment>" + body + "</walfragment>").utf8))
        let builder = WalDocument()
        parser.delegate = builder
        guard parser.parse(), let root = builder.children.first else { return nil }
        return root
    }

    static func number(_ attrs: [String: String], _ key: String) -> CGFloat {
        CGFloat(Double(attrs[key] ?? "") ?? 0)
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        let node = WalDocument()
        node.name = name.lowercased()
        node.attrs = Dictionary(uniqueKeysWithValues: attributes.map { ($0.key.lowercased(), $0.value) })
        stack.append(node)
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        guard let node = stack.popLast() else { return }
        if let parent = stack.last { parent.children.append(node) } else { children.append(node) }
    }

    func expandingIncludes(index: [String: URL], seen: inout Set<String>) -> WalDocument {
        var expanded: [WalDocument] = []
        for child in children {
            if child.name == "include", let file = child.attrs["file"]?.replacingOccurrences(of: "\\", with: "/") {
                let key = file.lowercased()
                let url = index[key] ?? index[(key as NSString).lastPathComponent]
                if let url, seen.insert(url.path).inserted, let parsed = WalDocument.parse(url) {
                    let inner = parsed.expandingIncludes(index: index, seen: &seen)
                    if inner.name == "winampabstractionlayer" || inner.name == "wasabixml" || inner.name == "walfragment" {
                        expanded.append(contentsOf: inner.children)
                    } else {
                        expanded.append(inner)
                    }
                    continue
                }
            }
            expanded.append(child.expandingIncludes(index: index, seen: &seen))
        }
        let copy = WalDocument()
        copy.name = name
        copy.attrs = attrs
        copy.children = expanded
        return copy
    }

    func bitmaps(index: [String: URL]) -> [String: CGImage] {
        var images: [String: CGImage] = [:]
        func visit(_ node: WalDocument) {
            if node.name == "bitmap", let id = node.attrs["id"], let file = node.attrs["file"]?
                .replacingOccurrences(of: "\\", with: "/") {
                let key = file.lowercased()
                if let url = index[key] ?? index[(key as NSString).lastPathComponent], let image = WalDocument.image(at: url) {
                    images[id.lowercased()] = WalDocument.crop(image, node.attrs)
                }
            }
            node.children.forEach(visit)
        }
        visit(self)
        return images
    }

    /// Layouts of these containers. A container with default_visible="0" is skipped.
    func layouts(in containers: Set<String>) -> [WalDocument] {
        var matched: [WalDocument] = []
        func visit(_ node: WalDocument, active: Bool) {
            if node.name == "container" {
                let id = node.attrs["id"]?.lowercased() ?? ""
                let on = containers.contains(id) && node.attrs["default_visible"] != "0"
                node.children.forEach { visit($0, active: on) }
                return
            }
            if node.name == "layout", active { matched.append(node) }
            node.children.forEach { visit($0, active: active) }
        }
        visit(self, active: false)
        return matched
    }

    /// The normal layout inside one of these containers. Fallback keeps a skin whose container has another id.
    func layout(containers: Set<String>, fallback: Bool) -> WalDocument? {
        var matched: [WalDocument] = []
        var any: [WalDocument] = []
        func visit(_ node: WalDocument, active: Bool) {
            if node.name == "container" {
                let id = node.attrs["id"]?.lowercased() ?? ""
                let on = containers.contains(id) && node.attrs["default_visible"] != "0"
                node.children.forEach { visit($0, active: on) }
                return
            }
            if node.name == "layout", active { matched.append(node) }
            if node.name == "layout" { any.append(node) }
            node.children.forEach { visit($0, active: active) }
        }
        visit(self, active: false)
        let layouts = matched.isEmpty && fallback ? any : matched
        return layouts.first { $0.attrs["id"]?.lowercased() == "normal" }
            ?? layouts.first { $0.attrs["id"]?.lowercased().hasSuffix("normal") == true }
            ?? layouts.first
    }

    /// The standard component window (playlist, when the skin does not draw its own).
    func standardFrame(bitmaps: [String: CGImage]) -> ModernLayout? {
        guard let def = groupDef("wasabi.frame.layout") else { return nil }
        var items: [ModernItem] = []
        def.place(at: .zero, bitmaps: bitmaps, into: &items)
        guard !items.isEmpty else { return nil }
        var layout = ModernLayout(size: CGSize(width: 275, height: 232), items: items)
        layout.stretches = true
        layout.insetTop = CGFloat(bitmaps["component.border.top"]?.height ?? 23)
        layout.insetLeft = CGFloat(bitmaps["component.border.left"]?.width ?? 4)
        layout.insetBottom = CGFloat(bitmaps["component.border.bottom"]?.height ?? 23)
        layout.insetRight = CGFloat(bitmaps["component.border.right"]?.width ?? 4)
        return layout
    }

    func groupDef(_ id: String) -> WalDocument? {
        if name == "groupdef", attrs["id"]?.lowercased() == id { return self }
        for child in children {
            if let found = child.groupDef(id) { return found }
        }
        return nil
    }

    func colors() -> [String: NSColor] {
        var found: [String: NSColor] = [:]
        func visit(_ node: WalDocument) {
            if node.name == "color", let id = node.attrs["id"]?.lowercased(), let value = node.attrs["value"] {
                let parts = value.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                if parts.count >= 3 {
                    found[id] = NSColor(srgbRed: CGFloat(parts[0]) / 255, green: CGFloat(parts[1]) / 255, blue: CGFloat(parts[2]) / 255, alpha: 1)
                }
            }
            node.children.forEach(visit)
        }
        visit(self)
        return found
    }

    /// `<group id="reel.spin"/>` is a copy of `<groupdef id="reel.spin">`, not an empty box.
    func inlineGroups() {
        var defs: [String: WalDocument] = [:]
        func collect(_ node: WalDocument) {
            if node.name == "groupdef", let id = node.attrs["id"]?.lowercased() { defs[id] = node }
            node.children.forEach(collect)
        }
        collect(self)
        func apply(_ node: WalDocument) {
            if node.name == "group", node.children.isEmpty,
               let id = node.attrs["id"]?.lowercased(), let def = defs[id] {
                node.children = def.children.map { $0.copy() }
            }
            node.children.forEach(apply)
        }
        apply(self)
    }

    func copy() -> WalDocument {
        let node = WalDocument()
        node.name = name
        node.attrs = attrs
        node.children = children.map { $0.copy() }
        return node
    }

    var maki: MakiObject?

    func collectContainers(into list: inout [WalDocument]) {
        if name == "container" { list.append(self); return }
        children.forEach { $0.collectContainers(into: &list) }
    }

    /// Builds the object tree scripts look up. Group definitions are not walked here: a layout's `<group id>` is the live copy.
    func attachMaki(runtime: MakiRuntime, parent: MakiObject, index: [String: URL]) {
        if name == "script" {
            let owner = (parent.kind == .group || parent.kind == .layout) ? parent : nil
            runtime.loadScript(file: attrs["file"], group: owner, param: attrs["param"] ?? "", index: index)
            return
        }
        let kind: MakiKind?
        switch name {
        case "container": kind = .container
        case "layout": kind = .layout
        case "group", "groupdef": kind = .group
        case "animatedlayer": kind = .animated
        case "text": kind = .text
        case "button", "togglebutton": kind = .button
        case "slider": kind = .slider
        case "layer", "status": kind = .layer
        default: kind = nil
        }
        guard let kind else {
            children.forEach { $0.attachMaki(runtime: runtime, parent: parent, index: index) }
            return
        }
        let object = MakiObject(kind: kind, id: attrs["id"] ?? "")
        object.runtime = runtime
        object.textColor = runtime.textColor
        if kind == .text {
            object.display = attrs["display"]?.lowercased() ?? ""
            object.alignRight = attrs["align"]?.lowercased() == "right"
        }
        parent.add(object)
        maki = object
        if kind == .container { runtime.addContainer(object) }
        children.forEach { $0.attachMaki(runtime: runtime, parent: object, index: index) }
    }

    func loadRemainingScripts(runtime: MakiRuntime, index: [String: URL]) {
        if name == "script" { runtime.loadScript(file: attrs["file"], group: nil, param: attrs["param"] ?? "", index: index) }
        children.forEach { $0.loadRemainingScripts(runtime: runtime, index: index) }
    }

    /// Appends this node's visible pieces. Groups move the origin; their children are not drawn as the group box.
    func place(at origin: CGPoint, bitmaps: [String: CGImage], into items: inout [ModernItem]) {
        let here = CGPoint(x: origin.x + WalDocument.number(attrs, "x"), y: origin.y + WalDocument.number(attrs, "y"))
        switch name {
        case "group", "groupdef", "layout":
            if name == "groupdef", let background = attrs["background"]?.lowercased(), let image = bitmaps[background] {
                var bg = ModernItem(frame: CGRect(x: here.x, y: here.y, width: 1, height: 1), image: image)
                bg.growWidth = true
                bg.growHeight = true
                items.append(bg)
            }
            children.forEach { $0.place(at: here, bitmaps: bitmaps, into: &items) }
        case "container", "winampabstractionlayer", "wasabixml", "skininfo", "include":
            children.forEach { $0.place(at: origin, bitmaps: bitmaps, into: &items) }
        case "layer", "button", "togglebutton", "slider", "status", "animatedlayer", "text", "vis":
            let imageId = (attrs["image"] ?? attrs["thumb"] ?? attrs["downimage"] ?? attrs["stopbitmap"])?.lowercased()
            // component.region.* is the window's click shape, painted on top of the frame in the XML but not on screen.
            if name == "layer", imageId?.contains("component.region") == true { return }
            var image = imageId.flatMap { bitmaps[$0] }
            let pinRight = attrs["relatx"] == "1"
            let pinBottom = attrs["relaty"] == "1"
            let growW = attrs["relatw"] == "1"
            let growH = attrs["relath"] == "1"
            let rawW = WalDocument.number(attrs, "w")
            let rawH = WalDocument.number(attrs, "h")
            let width = rawW > 0 ? rawW : CGFloat(image?.width ?? 0)
            let height = rawH > 0 ? rawH : CGFloat(image?.height ?? 0)
            let stretches = pinRight || pinBottom || growW || growH
            guard stretches || (width >= 1 && height >= 1) else { return }
            if name == "animatedlayer", let source = image, let maki {
                maki.setFilmstrip(source, frameWidth: max(width, 1), frameHeight: max(height, 1))
                if let pace = Double(attrs["speed"] ?? ""), pace > 0 { maki.speed = pace }
                maki.setLoop(attrs["autoreplay"] != "0")
                if attrs["autoplay"] == "1" { maki.play() }
            }
            // A filmstrip bitmap (reel.spin) is many frames tall. The element box is one frame, the top one.
            if let source = image, width >= 1, height >= 1, source.width > Int(width) || source.height > Int(height) {
                let rect = CGRect(x: 0, y: 0, width: min(source.width, Int(width)), height: min(source.height, Int(height)))
                image = source.cropping(to: rect) ?? source
            }
            let frame = CGRect(x: here.x, y: here.y, width: max(width, 1), height: max(height, 1))
            let raw = attrs["action"]?.uppercased()
            var param = attrs["param"]?.lowercased() ?? ""
            var action: String?
            if raw == "TOGGLE", param.contains("guid:pl") { action = "PLAYLIST" }
            else { action = raw }
            if name == "slider", action == nil,
               ((attrs["id"] ?? "") + (attrs["cfgattrib"] ?? "")).lowercased().contains("crossfade") {
                action = "CROSSFADE"
                if param.isEmpty { param = attrs["high"] ?? "10" }
            }
            let vertical = attrs["orientation"] == "vertical" || (attrs["orientation"] != "horizontal" && height > width)
            var item = ModernItem(frame: frame, image: image, action: action, slider: name == "slider", vertical: vertical, param: param.isEmpty ? nil : param, maki: maki)
            item.rectangularHit = attrs["rectrgn"] == "1"
            if name == "status" {
                item.isStatus = true
                if let id = attrs["playbitmap"]?.lowercased() { item.playImage = bitmaps[id] }
                if let id = attrs["pausebitmap"]?.lowercased() { item.pauseImage = bitmaps[id] }
            }
            if name == "vis" {
                item.spectrum = true
                item.bandColors = (1...16).compactMap { Self.rgb(attrs["colorband\($0)"]) }
                item.peakColor = Self.rgb(attrs["colorbandpeak"])
            }
            if stretches {
                item.pinRight = pinRight
                item.pinBottom = pinBottom
                item.growWidth = growW
                item.growHeight = growH
                item.rawX = here.x
                item.rawY = here.y
                item.rawW = rawW
                item.rawH = rawH
            }
            items.append(item)
            children.forEach { $0.place(at: here, bitmaps: bitmaps, into: &items) }
        default:
            children.forEach { $0.place(at: here, bitmaps: bitmaps, into: &items) }
        }
    }

    private static func rgb(_ text: String?) -> NSColor? {
        guard let text else { return nil }
        let parts = text.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count == 3 else { return nil }
        return NSColor(srgbRed: CGFloat(parts[0]) / 255, green: CGFloat(parts[1]) / 255, blue: CGFloat(parts[2]) / 255, alpha: 1)
    }

    private static func image(at url: URL) -> CGImage? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let decoded = BMPDecoder.decodeRLE(data) { return decoded }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// Bitmap x/y/w/h is one frame of a strip. Missing size means the whole file.
    private static func crop(_ image: CGImage, _ attrs: [String: String]) -> CGImage {
        let width = Int(number(attrs, "w")), height = Int(number(attrs, "h"))
        guard width > 0, height > 0 else { return image }
        let rect = CGRect(x: Int(number(attrs, "x")), y: Int(number(attrs, "y")), width: width, height: height)
        guard rect.maxX <= CGFloat(image.width), rect.maxY <= CGFloat(image.height) else { return image }
        return image.cropping(to: rect) ?? image
    }
}
