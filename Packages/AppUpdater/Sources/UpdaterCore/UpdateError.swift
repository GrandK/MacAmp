import Foundation

public enum UpdateError: LocalizedError, Equatable, Sendable {
    case badResponse(Int)
    case badManifest
    case otherApp(String)
    case badSignature
    case sizeMismatch
    case checksumMismatch
    case archive(String)
    case codeSignature(String)
    case unsupportedSystem(String)
    /// macOS runs the app from a random read-only copy (opened from Downloads or a disk image).
    case translocated
    case readOnlyVolume
    case notWritable(String)
    case helper(String)

    public var errorDescription: String? {
        switch self {
        case .badResponse(let status): return "The update server answered \(status)."
        case .badManifest: return "The update description could not be read."
        case .otherApp(let id): return "The update is for another app (\(id))."
        case .badSignature: return "The update is not signed by the developer's key, so it was not installed."
        case .sizeMismatch, .checksumMismatch: return "The downloaded file is not the one that was published. Try again later."
        case .archive(let detail): return "The update could not be unpacked: \(detail)"
        case .codeSignature(let detail): return "The new copy failed its code signature check: \(detail)"
        case .unsupportedSystem(let minimum): return "This version needs macOS \(minimum) or later."
        case .translocated: return "The app is running from a temporary copy macOS made. Move it to the Applications folder, open it from there and try again."
        case .readOnlyVolume: return "The app is running from a disk image. Copy it to the Applications folder, open it from there and try again."
        case .notWritable(let path): return "There is no permission to replace the app in \(path)."
        case .helper(let detail): return "The installer could not be started: \(detail)"
        }
    }

    /// Whether downloading the release by hand gets around it.
    public var isAboutLocation: Bool {
        switch self {
        case .translocated, .readOnlyVolume, .notWritable: return true
        default: return false
        }
    }
}
