import Foundation

/// Manages App Group shared container paths and deep-link routing between Share Extension and main app.
enum SharedContainer {
    static let appGroupIdentifier = "group.com.kit.VulpesWhisper"
    static let urlScheme = "vulpeswhisper"
    static let importHost = "import"

    /// Shared inbox directory where the Share Extension stages incoming audio/video files.
    static var inboxDirectory: URL? {
        guard let containerURL = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupIdentifier
        ) else {
            return nil
        }
        let inbox = containerURL.appendingPathComponent("SharedInbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        return inbox
    }

    /// Directory inside app Documents for retaining imported or recorded audio for History playback.
    static var retainedAudioDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let dir = docs.appendingPathComponent("RetainedAudio", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Builds `vulpeswhisper://import?file=<filename>`.
    static func makeImportURL(filename: String) -> URL? {
        var components = URLComponents()
        components.scheme = urlScheme
        components.host = importHost
        components.queryItems = [URLQueryItem(name: "file", value: filename)]
        return components.url
    }

    /// Resolves a deep-link URL `vulpeswhisper://import?file=<filename>` back to the staged file URL.
    static func resolveImportFileURL(from url: URL) -> URL? {
        guard url.scheme == urlScheme,
              url.host == importHost,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let filename = components.queryItems?.first(where: { $0.name == "file" })?.value,
              !filename.isEmpty,
              let inbox = inboxDirectory else {
            return nil
        }
        let sanitized = (filename as NSString).lastPathComponent
        let fileURL = inbox.appendingPathComponent(sanitized)
        return FileManager.default.fileExists(atPath: fileURL.path) ? fileURL : nil
    }

    /// Copies an audio file into `RetainedAudio` and returns the stored filename.
    static func retainAudioFile(from sourceURL: URL) -> String? {
        let ext = sourceURL.pathExtension.isEmpty ? "m4a" : sourceURL.pathExtension
        let filename = "\(UUID().uuidString).\(ext)"
        let destURL = retainedAudioDirectory.appendingPathComponent(filename)
        do {
            if FileManager.default.fileExists(atPath: destURL.path) {
                try FileManager.default.removeItem(at: destURL)
            }
            try FileManager.default.copyItem(at: sourceURL, to: destURL)
            return filename
        } catch {
            return nil
        }
    }

    static func retainedAudioURL(for filename: String?) -> URL? {
        guard let filename, !filename.isEmpty else { return nil }
        let url = retainedAudioDirectory.appendingPathComponent(filename)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}
