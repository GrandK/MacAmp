import AVFoundation
import Foundation
import SwiftUI

// Swift 5.9 added MainActor.assumeIsolated. Call sites already run on the main thread.
#if compiler(<5.9)
extension MainActor {
    static func assumeIsolated<T>(_ operation: @MainActor () throws -> T) rethrows -> T {
        dispatchPrecondition(condition: .onQueue(.main))
        return try withoutActuallyEscaping(operation) { fn in
            try unsafeBitCast(fn, to: (() throws -> T).self)()
        }
    }
}
#endif

extension AVAsynchronousKeyValueLoading {
    /// Reads properties after the pre-macOS 13 asynchronous load. macOS 13+ uses `load(_:)`.
    func macampLoaded<T>(_ keys: [String], _ read: @escaping () -> T) async -> T {
        await withCheckedContinuation { continuation in
            loadValuesAsynchronously(forKeys: keys) {
                continuation.resume(returning: read())
            }
        }
    }
}

extension AVAsset {
    func macampDuration() async -> CMTime? {
        if #available(macOS 13, *) { return try? await load(.duration) }
        return await macampLoaded(["duration"]) { self.duration }
    }

    func macampMetadata(common: Bool) async -> [AVMetadataItem] {
        if #available(macOS 13, *) {
            let items = (try? await load(.metadata)) ?? []
            guard common else { return items }
            return ((try? await load(.commonMetadata)) ?? []) + items
        }
        let keys = common ? ["commonMetadata", "metadata"] : ["metadata"]
        return await macampLoaded(keys) { common ? self.commonMetadata + self.metadata : self.metadata }
    }

    func macampTracks(withMediaType type: AVMediaType) async -> [AVAssetTrack] {
        if #available(macOS 13, *) { return (try? await loadTracks(withMediaType: type)) ?? [] }
        return await macampLoaded(["tracks"]) { self.tracks(withMediaType: type) }
    }

    func macampTrack(withTrackID id: CMPersistentTrackID) async throws -> AVAssetTrack? {
        if #available(macOS 13, *) { return try await loadTrack(withTrackID: id) }
        return await macampLoaded(["tracks"]) { self.track(withTrackID: id) }
    }

    func macampLegibleGroup() async -> AVMediaSelectionGroup? {
        if #available(macOS 13, *) { return try? await loadMediaSelectionGroup(for: .legible) }
        return await macampLoaded(["availableMediaCharacteristicsWithMediaSelectionOptions"]) {
            self.mediaSelectionGroup(forMediaCharacteristic: .legible)
        }
    }
}

extension AVAssetTrack {
    func macampIsPlayable() async -> Bool {
        if #available(macOS 13, *) { return (try? await load(.isPlayable)) == true }
        return await macampLoaded(["playable"]) { self.isPlayable }
    }

    func macampFormatDescriptions() async -> [CMFormatDescription] {
        if #available(macOS 13, *) { return (try? await load(.formatDescriptions)) ?? [] }
        return await macampLoaded(["formatDescriptions"]) { self.formatDescriptions as? [CMFormatDescription] ?? [] }
    }

    func macampSizeAndTransform() async -> (CGSize, CGAffineTransform) {
        if #available(macOS 13, *) { return (try? await load(.naturalSize, .preferredTransform)) ?? (.zero, .identity) }
        return await macampLoaded(["naturalSize", "preferredTransform"]) { (self.naturalSize, self.preferredTransform) }
    }

    func macampLanguages() async -> (tag: String?, code: String?) {
        if #available(macOS 13, *) {
            return ((try? await load(.extendedLanguageTag)) ?? nil, (try? await load(.languageCode)) ?? nil)
        }
        return await macampLoaded(["extendedLanguageTag", "languageCode"]) { (self.extendedLanguageTag, self.languageCode) }
    }

    func macampTimeRange() async throws -> CMTimeRange {
        if #available(macOS 13, *) { return try await load(.timeRange) }
        return await macampLoaded(["timeRange"]) { self.timeRange }
    }
}

extension AVMetadataItem {
    func macampValues() async -> (String?, NSNumber?, Data?) {
        if #available(macOS 13, *) { return (try? await load(.stringValue, .numberValue, .dataValue)) ?? (nil, nil, nil) }
        return await macampLoaded(["stringValue", "numberValue", "dataValue"]) { (self.stringValue, self.numberValue, self.dataValue) }
    }
}

extension AVAssetExportSession {
    /// `export()` arrived after macOS 12. The completion handler is the same export.
    func macampFinish() async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            exportAsynchronously { done.resume() }
        }
    }
}

extension View {
    /// `scrollContentBackground` is macOS 13. On macOS 12 the editor keeps the system background.
    @ViewBuilder func macampScrollBackgroundHidden() -> some View {
        if #available(macOS 13, *) { self.scrollContentBackground(.hidden) }
        else { self }
    }

    /// `View.underline()` is macOS 13. A link is already drawn as a link on macOS 12.
    @ViewBuilder func macampUnderlined() -> some View {
        if #available(macOS 13, *) { self.underline() }
        else { self }
    }
}

extension Locale {
    /// `Locale.language` is macOS 13. `languageCode` is the same identifier on macOS 12.
    var macampLanguageIdentifier: String? {
        if #available(macOS 13, *) { return language.languageCode?.identifier }
        return languageCode
    }
}
