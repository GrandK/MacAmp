import AppKit

/// Latest spectrum for every `<vis>` in the skin. The audio tap writes it; the windows only read it.
public final class SkinSpectrum {
    public static let shared = SkinSpectrum()
    public private(set) var levels: [Float] = []
    private var peaks: [Float] = []

    public func update(_ spectrum: [Float]) {
        if peaks.count != spectrum.count { peaks = [Float](repeating: 0, count: spectrum.count) }
        for i in spectrum.indices { peaks[i] = max(spectrum[i], peaks[i] * 0.94) }
        levels = spectrum
    }

    func peak(from start: Int, to end: Int) -> Float {
        guard start < peaks.count else { return 0 }
        return peaks[start..<min(end, peaks.count)].max() ?? 0
    }
}

extension ModernLayout {
    /// Bars inside a `<vis>`, bottom to top, in the skin's colorband colors. The view is flipped.
    func drawSpectrum(_ item: ModernItem, in box: CGRect, context: CGContext) {
        let bands = SkinSpectrum.shared.levels
        guard !bands.isEmpty else { return }
        let columns = max(1, Int(box.width) / 4)
        let step = box.width / CGFloat(columns)
        let barW = max(1, step - (box.width >= 8 ? 1 : 0))
        let colors = item.bandColors
        let rows = max(1, Int(box.height))
        for column in 0..<columns {
            let start = column * bands.count / columns
            let end = max(start + 1, (column + 1) * bands.count / columns)
            let level = CGFloat(min(1, bands[start..<min(end, bands.count)].max() ?? 0))
            let barH = min(box.height, (level * box.height).rounded())
            let x = box.minX + CGFloat(column) * step
            for row in 0..<Int(barH) {
                let color = colors.isEmpty ? NSColor.white : colors[min(colors.count - 1, row * colors.count / rows)]
                context.setFillColor(color.cgColor)
                context.fill(CGRect(x: x, y: box.maxY - 1 - CGFloat(row), width: barW, height: 1))
            }
            if let peak = item.peakColor {
                let height = min(box.height, (CGFloat(min(1, SkinSpectrum.shared.peak(from: start, to: end))) * box.height).rounded())
                if height > 0 {
                    context.setFillColor(peak.cgColor)
                    context.fill(CGRect(x: x, y: box.maxY - height, width: barW, height: 1))
                }
            }
        }
    }
}

/// The skin's analyzer container: its own chrome, spectrum painted in each vis rectangle.
final class AnalyzerWindowView: WinampControlView {
    var onClose: (() -> Void)?
    /// The receiver-amp uses the same chrome. False draws the analyzer.
    var thinger = false

    private var layout: ModernLayout? {
        let skin = SkinManager.shared.currentSkin
        return thinger ? skin?.modernThinger : skin?.modernAnalyzer
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext, let layout else { return }
        context.interpolationQuality = .none
        layout.draw(in: context, size: bounds.size) { _ in 0.5 }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let layout, let item = layout.item(at: point, in: bounds.size) {
            item.maki?.clicked()
            if item.action == "CLOSE" { onClose?(); return }
            PlayerCoordinator.shared.applySkinControl(action: item.action ?? "", param: item.param, fraction: nil,
                                                      source: thinger ? .thinger : .analyzer, frame: item.frame)
            return
        }
        guard let win = window as? WinampWindow else { return }
        win.startWindowDrag(with: event)
        trackWindowDrag(with: event, in: win)
    }
}
