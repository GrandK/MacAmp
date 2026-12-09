import AppKit
import CoreGraphics
import Foundation
import ImageIO

/// One piece of a Winamp 3/5 skin, in the skin's top-left coordinates.
public struct ModernItem {
    public var frame: CGRect
    public var image: CGImage?
    /// Uppercase Wasabi action (PLAY, SEEK, …). Nil is decoration.
    public var action: String?
    public var slider = false
    public var vertical = false
    /// Slider argument, such as an EQ band number or "preamp".
    public var param: String?
    /// Wasabi relatx/relaty/relatw/relath: the piece is placed from the far edge or stretches with the window.
    public var pinRight = false
    public var pinBottom = false
    public var growWidth = false
    public var growHeight = false
    public var rawX: CGFloat = 0
    public var rawY: CGFloat = 0
    public var rawW: CGFloat = 0
    public var rawH: CGFloat = 0
    /// The script object for this piece, when the skin is a .wal.
    public var maki: MakiObject? = nil
    /// A `<status>` swaps stop / play / pause pictures. No picture for the current state means the piece hides.
    public var isStatus = false
    public var playImage: CGImage?
    public var pauseImage: CGImage?
    /// A `<vis>` rectangle. Bars use the skin's colorband colors, bottom to top.
    public var spectrum = false
    public var bandColors: [NSColor] = []
    public var peakColor: NSColor?
    /// rectrgn="1": the whole rectangle receives clicks, including clear pixels.
    public var rectangularHit = false

    /// The bitmap to paint. A status with no play picture hides while a track is playing, so the animation under it shows.
    public func shownImage(for playback: PlayerStatus) -> CGImage? {
        let painted = maki?.picture ?? image
        guard isStatus else { return painted }
        switch playback {
        case .playing: return playImage
        case .paused: return pauseImage ?? painted
        case .stopped: return painted
        }
    }

    public func rect(in size: CGSize) -> CGRect {
        guard pinRight || pinBottom || growWidth || growHeight else { return frame }
        let x = rawX + (pinRight ? size.width : 0)
        let y = rawY + (pinBottom ? size.height : 0)
        var w = rawW
        var h = rawH
        if growWidth { w += size.width } else if w <= 0 { w = CGFloat(image?.width ?? 1) }
        if growHeight { h += size.height } else if h <= 0 { h = CGFloat(image?.height ?? 1) }
        return CGRect(x: x, y: y, width: max(1, w), height: max(1, h))
    }
}

/// The windows a .wal describes. The playlist is the standard frame when the skin has no playlist container.
public struct ModernWindows {
    public var player: ModernLayout
    public var playerLayouts: [String: ModernLayout] = [:]
    public var equalizer: ModernLayout?
    public var equalizerLayouts: [String: ModernLayout] = [:]
    public var playlist: ModernLayout?
    /// The shared component frame (library, video, minibrowser). The playlist uses it when the skin has no playlist of its own.
    public var component: ModernLayout?
    /// The analyzer container, when the skin has one. The default layout.
    public var analyzer: ModernLayout?
    /// Every layout of the analyzer container, keyed by its id.
    public var analyzerLayouts: [String: ModernLayout] = [:]
    /// The receiver-amp container (thinger), when the skin has one.
    public var thinger: ModernLayout?
    public var thingerLayouts: [String: ModernLayout] = [:]
    public var textColor: NSColor?
    public var currentColor: NSColor?
    public var listBackground: NSColor?
    public var selectedBackground: NSColor?
    public var maki: MakiRuntime?
}

/// The main container of a .wal skin. Scripts move the pieces after the window is built.
public struct ModernLayout {
    /// Layout id from the skin, such as `analyzer.normal.blue`.
    public var id = ""
    public var size: CGSize
    public var items: [ModernItem]
    /// The piece stretches to the window instead of choosing the window's size. Used for the standard playlist frame.
    public var stretches = false
    public var insetTop: CGFloat = 0
    public var insetLeft: CGFloat = 0
    public var insetBottom: CGFloat = 0
    public var insetRight: CGFloat = 0

    public var hasSpectrum: Bool { items.contains { $0.spectrum } }

    /// Nil when the folder has no usable modern layout.
    static func load(directory: URL) -> ModernWindows? {
        let index = fileIndex(directory)
        guard let xml = index["skin.xml"] ?? index.values.first(where: { $0.lastPathComponent.lowercased() == "skin.xml" }),
              let root = WalDocument.parse(xml) else { return nil }
        var seen: Set<String> = [xml.path]
        let tree = root.expandingIncludes(index: index, seen: &seen)
        let bitmaps = tree.bitmaps(index: index)
        tree.inlineGroups()
        let runtime = MakiRuntime()
        runtime.skinName = directory.lastPathComponent
        if let text = tree.colors()["pledit.text"] { runtime.textColor = text }
        let host = MakiObject(kind: .gui, id: "")
        host.runtime = runtime
        var containers: [WalDocument] = []
        tree.collectContainers(into: &containers)
        for container in containers { container.attachMaki(runtime: runtime, parent: host, index: index) }
        tree.loadRemainingScripts(runtime: runtime, index: index)
        let playerLayouts = makeLayouts(tree, containers: ["main", "player"], bitmaps: bitmaps, collapse: true)
        guard let player = playerLayouts["normal"] ?? playerLayouts.values.first else { return nil }
        let equalizerLayouts = makeLayouts(tree, containers: ["eq", "equalizer"], bitmaps: bitmaps, collapse: true)
        let equalizer = equalizerLayouts["eq.normal"] ?? equalizerLayouts.first { $0.key.hasSuffix("normal") }?.value ?? equalizerLayouts.values.first
        let component = tree.standardFrame(bitmaps: bitmaps)
        let playlist = tree.layout(containers: ["pl", "pledit", "playlist", "pe"], fallback: false).flatMap {
            makeLayout($0, bitmaps: bitmaps, collapse: true)
        } ?? component
        let analyzerLayouts = makeLayouts(tree, containers: ["analyzer"], bitmaps: bitmaps, collapse: false)
        let analyzer = analyzerLayouts["analyzer.normal"]
            ?? analyzerLayouts.first { $0.key.hasSuffix("normal") }?.value
            ?? analyzerLayouts.values.first
        let thingerLayouts = makeLayouts(tree, containers: ["thinger"], bitmaps: bitmaps, collapse: false)
        let thinger = thingerLayouts["normal"] ?? thingerLayouts.values.first
        let colors = tree.colors()
        runtime.start()
        return ModernWindows(player: player, playerLayouts: playerLayouts, equalizer: equalizer, equalizerLayouts: equalizerLayouts,
                             playlist: playlist, component: component,
                             analyzer: analyzer, analyzerLayouts: analyzerLayouts, thinger: thinger, thingerLayouts: thingerLayouts,
                             textColor: colors["pledit.text"],
                             currentColor: colors["pledit.text.current"],
                             listBackground: colors["pledit.dir.workingbg"] ?? colors["studio.textbar.background"],
                             selectedBackground: colors["studio.list.item.selected"], maki: runtime)
    }

    private static func makeLayout(_ layout: WalDocument, bitmaps: [String: CGImage], collapse: Bool) -> ModernLayout? {
        var items: [ModernItem] = []
        if let background = layout.attrs["background"]?.lowercased(), let image = bitmaps[background] {
            items.append(ModernItem(frame: CGRect(x: 0, y: 0, width: CGFloat(image.width), height: CGFloat(image.height)), image: image))
        }
        layout.place(at: .zero, bitmaps: bitmaps, into: &items)
        if collapse { items = collapseAlternateButtons(items) }
        let width = max(WalDocument.number(layout.attrs, "w"), items.map(\.frame.maxX).max() ?? 0)
        let height = max(WalDocument.number(layout.attrs, "h"), items.map(\.frame.maxY).max() ?? 0)
        guard width >= 1, height >= 1 else { return nil }
        var built = ModernLayout(size: CGSize(width: width, height: height), items: items)
        built.id = layout.attrs["id"]?.lowercased() ?? ""
        return built
    }

    private static func makeLayouts(_ tree: WalDocument, containers: [String], bitmaps: [String: CGImage], collapse: Bool) -> [String: ModernLayout] {
        var layouts: [String: ModernLayout] = [:]
        for node in tree.layouts(in: Set(containers)) {
            guard let built = makeLayout(node, bitmaps: bitmaps, collapse: collapse), !built.id.isEmpty else { continue }
            layouts[built.id] = built
        }
        return layouts
    }

    public func draw(in context: CGContext, size: CGSize, fraction: (ModernItem) -> Double) {
        for index in items.indices {
            let item = items[index]
            if let choice = alternateIndex(matching: item.frame), choice != index { continue }
            if item.maki?.hidden == true { continue }
            let image = item.shownImage(for: AudioEngine.shared.status)
            let text = item.maki?.shownText() ?? ""
            if item.spectrum {
                let box = item.rect(in: size)
                if box.width >= 1, box.height >= 1 { drawSpectrum(item, in: box, context: context) }
            }
            if image == nil && text.isEmpty { continue }
            let box = item.rect(in: size)
            guard box.width >= 1, box.height >= 1 else { continue }
            let alpha = CGFloat(item.maki?.alpha ?? 255) / 255
            if alpha <= 0 { continue }
            let faded = alpha < 0.999
            if faded { context.saveGState(); context.setAlpha(alpha) }
            if let image, item.slider {
                let thumb = CGSize(width: CGFloat(image.width), height: CGFloat(image.height))
                let along = fraction(item)
                let dest: CGRect
                if item.vertical {
                    let travel = max(0, box.height - thumb.height)
                    dest = CGRect(x: box.midX - thumb.width / 2, y: box.minY + travel * CGFloat(1 - along),
                                  width: thumb.width, height: thumb.height)
                } else {
                    let travel = max(0, box.width - thumb.width)
                    dest = CGRect(x: box.minX + travel * CGFloat(along), y: box.midY - thumb.height / 2,
                                  width: thumb.width, height: thumb.height)
                }
                context.drawSkinImage(image, in: dest)
            } else if let image, item.growWidth || item.growHeight {
                context.saveGState()
                context.clip(to: box)
                var y = box.minY
                while y < box.maxY - 0.5 {
                    var x = box.minX
                    while x < box.maxX - 0.5 {
                        context.drawSkinImage(image, in: CGRect(x: x, y: y, width: CGFloat(image.width), height: CGFloat(image.height)))
                        x += CGFloat(image.width)
                    }
                    y += CGFloat(image.height)
                }
                context.restoreGState()
            } else if let image {
                context.drawSkinImage(image, in: box)
            }
            if !text.isEmpty { drawModernText(text, in: box, context: context, alignRight: item.maki?.alignRight == true, color: item.maki?.textColor) }
            if faded { context.restoreGState() }
        }
    }

    public func item(at point: CGPoint, in size: CGSize) -> ModernItem? {
        var solid: [Int] = []
        var clear: [Int] = []
        for index in items.indices {
            let item = items[index]
            if let choice = alternateIndex(matching: item.frame), choice != index { continue }
            guard item.maki?.hidden != true, (item.maki?.alpha ?? 255) > 0 else { continue }
            let clickable = item.action != nil || item.maki?.kind == .button || item.maki?.kind == .slider
            let box = item.rect(in: size)
            guard clickable, box.contains(point) else { continue }
            let volume = item.action == "VOLUME_UP" || item.action == "VOLUME_DOWN"
            // A button picture often covers the title buttons beside it; a clear pixel lets the click through.
            if item.slider || item.rectangularHit || volume || item.image == nil {
                solid.append(index)
                continue
            }
            let u = (point.x - box.minX) / box.width
            let v = (point.y - box.minY) / box.height
            if Self.pixelIsOpaque(item.image!, u, v) { solid.append(index) } else { clear.append(index) }
        }
        // Ink wins. A clear picture still receives the click when nothing painted sits under the pointer.
        let hits = solid.isEmpty ? clear : solid
        guard let top = hits.last else { return nil }
        let item = items[top]
        // The big volume knob is two buttons on one rectangle: the left half lowers it.
        if item.action == "VOLUME_UP" || item.action == "VOLUME_DOWN" {
            let want = point.x < item.rect(in: size).midX ? "VOLUME_DOWN" : "VOLUME_UP"
            if let side = hits.last(where: { items[$0].action == want }) { return items[side] }
        }
        return item
    }

    /// True when the skin bitmap has ink at this point. Clear and Winamp chroma (magenta, cyan) are not a button.
    private static func pixelIsOpaque(_ image: CGImage, _ u: CGFloat, _ v: CGFloat) -> Bool {
        let x = min(image.width - 1, max(0, Int(u * CGFloat(image.width))))
        let y = min(image.height - 1, max(0, Int(v * CGFloat(image.height))))
        guard let pixel = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)),
              let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
              let data = ctx.data else { return true }
        ctx.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let raw = data.bindMemory(to: UInt8.self, capacity: 4)
        let r = raw[0], g = raw[1], b = raw[2], a = raw[3]
        if a <= 16 { return false }
        let magenta = r >= 250 && g <= 5 && b >= 250
        let cyan = r <= 10 && (abs(Int(g) - 198) <= 10 || g >= 245) && b >= 245
        return !magenta && !cyan
    }

    /// Buttons piled on one rectangle (the gold skin's row of window buttons). One of them is shown.
    public func alternateIndex(matching frame: CGRect) -> Int? {
        let indexes = items.indices.filter { items[$0].frame == frame && items[$0].action != nil }
        guard indexes.count >= 3 else { return nil }
        let choice = SkinManager.shared.currentSkin?.alternateButton ?? 0
        return indexes[choice % indexes.count]
    }

    private func drawModernText(_ text: String, in box: CGRect, context: CGContext, alignRight: Bool, color: NSColor?) {
        let font = NSFont.monospacedDigitSystemFont(ofSize: max(6, min(8, box.height)), weight: .regular)
        let style = NSMutableParagraphStyle()
        style.alignment = alignRight ? .right : .left
        style.lineBreakMode = .byClipping
        context.saveGState()
        context.clip(to: box)
        NSString(string: text).draw(in: box, withAttributes: [
            .font: font, .foregroundColor: color ?? NSColor.white, .paragraphStyle: style
        ])
        context.restoreGState()
    }

    /// Several buttons on one rectangle are modes a script swaps. One of them is drawn.
    private static func collapseAlternateButtons(_ items: [ModernItem]) -> [ModernItem] {
        let handled: Set<String> = ["PLAY", "PAUSE", "STOP", "PREV", "PREVIOUS", "NEXT", "EJECT",
                                    "EQ", "EQ_TOGGLE", "PE", "PE_TOGGLE", "PLAYLIST", "SEEK",
                                    "VOLUME", "VOLUME_UP", "VOLUME_DOWN", "PAN", "CLOSE", "MINIMIZE"]
        func key(_ frame: CGRect) -> String {
            "\(Int(frame.minX)):\(Int(frame.minY)):\(Int(frame.width)):\(Int(frame.height))"
        }
        var groups: [String: [Int]] = [:]
        for (index, item) in items.enumerated() { groups[key(item.frame), default: []].append(index) }
        var drop: Set<Int> = []
        for indexes in groups.values {
            let acted = indexes.filter { items[$0].action != nil }
            guard acted.count >= 3 else { continue }
            // A stack of window buttons stays; the window shows one and a click moves to the next.
            if acted.contains(where: { items[$0].action == "TOGGLE" || items[$0].action == "TRACKINFO" }) { continue }
            let pick = acted.first { items[$0].action == "PLAYLIST" }
                ?? acted.first { handled.contains(items[$0].action ?? "") }
                ?? acted[0]
            for index in indexes where index != pick { drop.insert(index) }
        }
        return items.enumerated().compactMap { drop.contains($0.offset) ? nil : $0.element }
    }

    private static func fileIndex(_ directory: URL) -> [String: URL] {
        var index: [String: URL] = [:]
        guard let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return index }
        for case let url as URL in enumerator {
            let relative = url.path.dropFirst(directory.path.count).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            index[relative.lowercased()] = url
            index[url.lastPathComponent.lowercased()] = url
        }
        return index
    }
}

private final class WalDocument: NSObject, XMLParserDelegate {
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
