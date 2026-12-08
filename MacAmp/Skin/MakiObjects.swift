import AppKit
import Foundation

/// The built-in classes a script can hold. Unknown GUIDs stay plain objects.
public enum MakiKind {
    case object, system, container, layout, group, timer, animated, text, button, slider, layer, gui

    var guid: String {
        switch self {
        case .system: return "D6F50F64-93FA-49B7-93F1-BA66EFAE3E98"
        default: return ""
        }
    }

    static func from(guid: String) -> MakiKind {
        switch guid.uppercased() {
        case "D6F50F64-93FA-49B7-93F1-BA66EFAE3E98": return .system
        case "E90DC47B-840D-4AE7-B02C-040BD275F7FC": return .container
        case "60906D4E-537E-482E-B004-CC9461885672": return .layout
        case "45BE95E5-2072-4191-935C-BB5FF9F117FD": return .group
        case "5D0C5BB6-7DE1-4B1F-A70F-8D1659941941": return .timer
        case "6B64CD27-5A26-4C4B-8C59-E6A70CF6493A": return .animated
        case "EFAA8672-310E-41FA-B7DC-85A9525BCB4B": return .text
        case "698EDDCD-8F1E-4FEC-9B12-F944F909FF45", "B4DCCFFF-81FE-4BCC-961B-720FD5BE0FFF": return .button
        case "62B65E3F-375E-408D-8DEA-76814AB91B77": return .slider
        case "5AB9FA15-9A7D-4557-ABC8-6557A6C67CA9": return .layer
        case "4EE3E199-C636-4BEC-97CD-78BC9C8628B0": return .gui
        default: return .object
        }
    }
}

/// One skin object a script can find, move, or listen to.
public final class MakiObject {
    public let kind: MakiKind
    public var id = ""
    var guid = ""
    weak var runtime: MakiRuntime?
    weak var parent: MakiObject?
    var children: [MakiObject] = []
    public var hidden = false
    public var alpha = 255
    public var picture: CGImage?
    var display = ""
    var alignRight = false
    var textColor = NSColor(srgbRed: 203 / 255, green: 195 / 255, blue: 148 / 255, alpha: 1)
    private var literal: String?
    private var alternate: String?
    private var filmstrip: CGImage?
    private var frameSize = CGSize.zero
    private var frameCount = 1
    private var horizontal = false
    private var startFrame = 0
    private var endFrame = 0
    var speed = 100.0
    private var loop = true
    private var scriptTimer: Timer?
    private var animTimer: Timer?
    var position = 0

    init(kind: MakiKind, id: String, guid: String = "") {
        self.kind = kind
        self.id = id
        self.guid = guid
    }

    func add(_ child: MakiObject) {
        child.parent = self
        children.append(child)
    }

    func find(_ id: String) -> MakiObject? {
        let key = id.lowercased()
        if self.id.lowercased() == key { return self }
        for child in children {
            if let found = child.find(key) { return found }
        }
        return nil
    }

    /// A layout id is also used on the button that switches to it. Only a real layout counts.
    func layout(_ id: String) -> MakiObject? {
        let key = id.lowercased()
        if kind == .layout && self.id.lowercased() == key { return self }
        for child in children {
            if let found = child.layout(key) { return found }
        }
        return nil
    }

    func child(_ id: String) -> MakiObject? {
        let key = id.lowercased()
        for child in children {
            if child.id.lowercased() == key { return child }
            if let found = child.child(key) { return found }
        }
        return nil
    }

    func ancestor(_ kind: MakiKind) -> MakiObject? {
        var node = parent
        while let current = node {
            if current.kind == kind { return current }
            node = current.parent
        }
        return nil
    }

    func setLoop(_ on: Bool) { loop = on }

    func setFilmstrip(_ image: CGImage, frameWidth: CGFloat, frameHeight: CGFloat) {
        filmstrip = image
        frameSize = CGSize(width: max(1, frameWidth), height: max(1, frameHeight))
        let wide = image.width > Int(frameWidth) + 1 && image.height <= Int(frameHeight) + 1
        horizontal = wide
        let count = wide ? image.width / Int(frameSize.width) : image.height / Int(frameSize.height)
        frameCount = max(1, count)
        endFrame = frameCount - 1
        show(0)
    }

    func play() {
        animTimer?.invalidate()
        if speed < 1 || frameCount <= 1 {
            show(endFrame)
            return
        }
        let delay = max(0.02, speed / 1000)
        let timer = Timer(timeInterval: delay, repeats: true) { [weak self] _ in self?.advance() }
        animTimer = timer
        runtime?.keep(timer)
        RunLoop.main.add(timer, forMode: .common)
    }

    func stop() {
        scriptTimer?.invalidate()
        animTimer?.invalidate()
        scriptTimer = nil
        animTimer = nil
    }

    func shownText() -> String {
        if let alternate { return alternate }
        if let literal { return literal }
        switch display {
        case "time":
            let seconds = Int(AudioEngine.shared.currentTime)
            return String(format: "%d:%02d", seconds / 60, seconds % 60)
        case "songname", "songinfo", "songtitle":
            return PlayerCoordinator.shared.playlist.currentTrack?.displayName ?? ""
        default:
            return ""
        }
    }

    func clicked() { runtime?.emit("onleftclick", from: self) }

    func mouse(_ down: Bool) {
        runtime?.emit(down ? "onleftbuttondown" : "onleftbuttonup", from: self, args: [.int(0), .int(0)])
    }

    func slider(_ fraction: Double, finished: Bool) {
        position = Int((min(1, max(0, fraction)) * 255).rounded())
        runtime?.emit(finished ? "onsetfinalposition" : "onsetposition", from: self, args: [.int(position)])
    }

    private func advance() {
        var frame = (endFrame >= startFrame ? shown + 1 : shown - 1)
        if frame > max(startFrame, endFrame) || frame < min(startFrame, endFrame) {
            if loop { frame = startFrame } else { animTimer?.invalidate(); return }
        }
        show(frame)
    }

    private var shown = 0
    public var currentFrame: Int { shown }

    private func show(_ frame: Int) {
        shown = min(max(0, frame), frameCount - 1)
        guard let filmstrip else { runtime?.changed(); return }
        let width = Int(frameSize.width), height = Int(frameSize.height)
        let origin = horizontal ? CGPoint(x: shown * width, y: 0) : CGPoint(x: 0, y: shown * height)
        let rect = CGRect(origin: origin, size: CGSize(width: width, height: height))
        if let crop = filmstrip.cropping(to: rect) { picture = crop }
        runtime?.changed()
    }

    fileprivate func call(_ name: String, _ args: [MakiValue]) -> MakiValue {
        switch name {
        case "getscriptgroup": return .object(runtime?.scriptGroup)
        case "getparam": return .string(runtime?.scriptParam ?? "")
        case "getcontainer":
            if let id = args.first?.string, !id.isEmpty { return .object(runtime?.container(id)) }
            return .object(kind == .container ? self : ancestor(.container))
        case "getlayout": return .object(layout(args.first?.string ?? ""))
        case "getobject", "findobject": return .object(child(args.first?.string ?? ""))
        case "newgroup": return .object(runtime?.makeGroup(args.first?.string ?? ""))
        case "messagebox":
            print("MAKI: \(args.first?.string ?? "")")
            return .int(1)
        case "navigateurl":
            if let text = args.first?.string, let url = URL(string: text) { NSWorkspace.shared.open(url) }
            return .int(0)
        case "getruntimeversion": return .double(2)
        case "getskinname": return .string(runtime?.skinName ?? "")
        case "gettimeofday": return .int(MakiRuntime.millisecondsSinceMidnight())
        case "getprivateint": return .int(runtime?.privateInt(args, default: args.count > 2 ? args[2].int : 0) ?? 0)
        case "setprivateint":
            runtime?.setPrivateInt(args)
            return .int(0)
        case "getplayitemstring": return .string(PlayerCoordinator.shared.playlist.currentTrack?.displayName ?? "")
        case "getplayitemlength": return .int(Int(AudioEngine.shared.fileDuration.rounded()))
        case "getleftvumeter": return .int(runtime?.meter.0 ?? 0)
        case "getrightvumeter": return .int(runtime?.meter.1 ?? 0)
        case "integertostring": return .string(String(args.first?.int ?? 0))
        case "stringtointeger": return .int(args.first?.int ?? 0)
        case "integertotime": return .string(MakiRuntime.clock(args.first?.int ?? 0, hours: false))
        case "integertolongtime": return .string(MakiRuntime.clock(args.first?.int ?? 0, hours: true))
        case "strlen": return .int(args.first?.string.count ?? 0)
        case "strleft":
            let text = args.first?.string ?? ""
            let count = max(0, args.count > 1 ? args[1].int : 0)
            return .string(String(text.prefix(count)))
        case "gettoken":
            let parts = (args.first?.string ?? "").components(separatedBy: args.count > 1 ? args[1].string : "")
            let index = args.count > 2 ? args[2].int : 0
            return .string(parts.indices.contains(index) ? parts[index] : "")
        case "setdelay":
            speed = Double(max(10, args.first?.int ?? 50))
            return .int(0)
        case "start":
            guard kind == .timer else { play(); return .int(0) }
            scriptTimer?.invalidate()
            let timer = Timer(timeInterval: max(0.01, speed / 1000), repeats: true) { [weak self] _ in
                guard let self else { return }
                self.runtime?.emit("ontimer", from: self)
            }
            scriptTimer = timer
            runtime?.keep(timer)
            RunLoop.main.add(timer, forMode: .common)
            return .int(0)
        case "stop":
            stop()
            return .int(0)
        case "getlength": return .int(frameCount)
        case "setspeed":
            speed = args.first?.double ?? speed
            return .int(0)
        case "setstartframe":
            startFrame = args.first?.int ?? 0
            return .int(0)
        case "setendframe":
            endFrame = args.first?.int ?? 0
            return .int(0)
        case "gotoframe":
            show(args.first?.int ?? 0)
            return .int(0)
        case "play":
            play()
            return .int(0)
        case "setalpha":
            alpha = args.first?.int ?? 255
            runtime?.changed()
            return .int(0)
        case "getalpha": return .int(alpha)
        case "hide":
            hidden = true
            runtime?.changed()
            return .int(0)
        case "show":
            hidden = false
            runtime?.changed()
            return .int(0)
        case "settext":
            literal = args.first?.string ?? ""
            runtime?.changed()
            return .int(0)
        case "setalternatetext":
            let text = args.first?.string ?? ""
            alternate = text.isEmpty ? nil : text
            runtime?.changed()
            return .int(0)
        case "setxmlparam":
            if args.first?.string.lowercased() == "alpha" { alpha = args.count > 1 ? args[1].int : alpha }
            runtime?.changed()
            return .int(0)
        case "init": return .int(1)
        default: return .int(0)
        }
    }
}

/// Loads every script in a skin and delivers the events the player already knows about.
public final class MakiRuntime {
    public var meter = (0, 0)
    public var onChanged: (() -> Void)?
    public var skinName = ""
    var textColor = NSColor(srgbRed: 203 / 255, green: 195 / 255, blue: 148 / 255, alpha: 1)
    private var containers: [MakiObject] = []
    private var scripts: [MakiScript] = []
    private var timers: [Timer] = []
    private var privates: [String: Int] = [:]
    private var stopped = false
    fileprivate var scriptGroup: MakiObject?
    fileprivate var scriptParam = ""

    public static func selfCheck() -> Bool { MakiProgram.selfCheck() }

    func keep(_ timer: Timer) { timers.append(timer) }
    func changed() { onChanged?() }

    func addContainer(_ object: MakiObject) { containers.append(object) }

    func container(_ id: String) -> MakiObject? {
        containers.first { $0.id.lowercased() == id.lowercased() }
    }

    func makeGroup(_ id: String) -> MakiObject {
        let group = MakiObject(kind: .group, id: id)
        group.runtime = self
        return group
    }

    func privateInt(_ args: [MakiValue], default fallback: Int) -> Int {
        privates[Self.key(args)] ?? fallback
    }

    func setPrivateInt(_ args: [MakiValue]) {
        guard args.count > 2 else { return }
        privates[Self.key(args)] = args[2].int
    }

    func emit(_ event: String, from object: MakiObject, args: [MakiValue] = []) {
        guard !stopped else { return }
        for script in scripts { script.deliver(event, from: object, args: args, runtime: self) }
    }

    public func broadcast(_ event: String) {
        guard !stopped else { return }
        for script in scripts { script.deliver(event, from: script.system, args: [], runtime: self) }
    }

    private var loadedFiles: Set<String> = []

    func loadScript(file: String?, group: MakiObject?, param: String, index: [String: URL]) {
        guard let file else { return }
        let key = file.replacingOccurrences(of: "\\", with: "/").lowercased()
        guard loadedFiles.insert(key).inserted else { return }
        guard let url = index[key] ?? index[(key as NSString).lastPathComponent],
              let data = try? Data(contentsOf: url),
              let program = try? MakiProgram.load(data, name: url.lastPathComponent) else { return }
        let script = MakiScript(program: program, group: group, param: param)
        script.system.runtime = self
        scripts.append(script)
    }

    public func start() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.start() }
            return
        }
        for script in scripts { script.deliver("onscriptloaded", from: script.system, args: [], runtime: self) }
    }

    public func stop() {
        stopped = true
        for script in scripts { script.deliver("onscriptunloading", from: script.system, args: [], runtime: self) }
        timers.forEach { $0.invalidate() }
        timers.removeAll()
    }

    public var scriptCount: Int { scripts.count }

    public func object(id: String) -> MakiObject? {
        for container in containers {
            if let found = container.find(id) { return found }
        }
        return nil
    }

    static func clock(_ seconds: Int, hours: Bool) -> String {
        let value = max(0, seconds)
        if hours { return String(format: "%d:%02d:%02d", value / 3600, (value / 60) % 60, value % 60) }
        return String(format: "%d:%02d", value / 60, value % 60)
    }

    static func millisecondsSinceMidnight() -> Int {
        let parts = Calendar.current.dateComponents([.hour, .minute, .second, .nanosecond], from: Date())
        let seconds = (parts.hour ?? 0) * 3600 + (parts.minute ?? 0) * 60 + (parts.second ?? 0)
        return seconds * 1000 + (parts.nanosecond ?? 0) / 1_000_000
    }

    private static func key(_ args: [MakiValue]) -> String {
        let section = args.first?.string ?? ""
        let item = args.count > 1 ? args[1].string : ""
        return section + "\u{0}" + item
    }
}

private final class MakiScript {
    let program: MakiProgram
    let system: MakiObject
    let slots: [MakiSlot]
    let group: MakiObject?
    let param: String

    init(program: MakiProgram, group: MakiObject?, param: String) {
        self.program = program
        self.group = group
        self.param = param
        system = MakiObject(kind: .system, id: "", guid: MakiKind.system.guid)
        slots = program.makeSlots(system: system)
    }

    func deliver(_ event: String, from object: MakiObject, args: [MakiValue], runtime: MakiRuntime) {
        runtime.scriptGroup = group
        runtime.scriptParam = param
        do { try program.deliver(event, from: object, slots: slots, args: args, runtime: runtime) }
        catch { print("MAKI \(program.name): \(error)") }
    }
}

func makiInvoke(_ name: String, _ object: MakiObject?, _ args: [MakiValue], _ runtime: MakiRuntime) -> MakiValue {
    guard let object else { return name == "getruntimeversion" ? .double(2) : .int(0) }
    object.runtime = runtime
    return object.call(name, args)
}

func makiMake(_ guid: String, _ runtime: MakiRuntime) -> MakiObject {
    let object = MakiObject(kind: MakiKind.from(guid: guid), id: "", guid: guid)
    object.runtime = runtime
    return object
}
