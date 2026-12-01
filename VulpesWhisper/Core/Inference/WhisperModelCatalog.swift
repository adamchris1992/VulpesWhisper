import Foundation
import Observation
import WhisperKit

/// Metadata describing a curated CoreML Whisper model from `argmaxinc/whisperkit-coreml`.
struct WhisperModelSpec: Identifiable, Hashable, Sendable {
    let id: String
    let displayName: String
    let shortName: String
    let estimatedSizeLabel: String
    let deviceTag: String
    let summary: String
    let repo: String

    static let defaultRepo = "argmaxinc/whisperkit-coreml"

    static let curated: [WhisperModelSpec] = [
        WhisperModelSpec(
            id: "openai_whisper-small",
            displayName: "Whisper Small",
            shortName: "small",
            estimatedSizeLabel: "~217 MB",
            deviceTag: "Fastest • Low Thermal",
            summary: "Ultra-fast inference with minimal battery and thermal impact for quick notes.",
            repo: defaultRepo
        ),
        WhisperModelSpec(
            id: "openai_whisper-large-v3-v20240930_626MB",
            displayName: "Large v3 Turbo",
            shortName: "large-v3-turbo",
            estimatedSizeLabel: "~626 MB",
            deviceTag: "Recommended Daily Driver",
            summary: "Best balance of multilingual accuracy, speed, and memory footprint on iPhone.",
            repo: defaultRepo
        ),
        WhisperModelSpec(
            id: "openai_whisper-large-v3",
            displayName: "Whisper Large v3",
            shortName: "large-v3",
            estimatedSizeLabel: "~1.5 GB",
            deviceTag: "Max Accuracy • Batch Files",
            summary: "Full-capacity model ideal for complex terminology and long-form file imports.",
            repo: defaultRepo
        )
    ]

    static func spec(for variant: String) -> WhisperModelSpec {
        curated.first(where: { $0.id == variant }) ?? WhisperModelSpec(
            id: variant,
            displayName: variant,
            shortName: variant,
            estimatedSizeLabel: "Custom",
            deviceTag: "On-Device",
            summary: "CoreML Whisper model variant.",
            repo: defaultRepo
        )
    }
}

/// Manages local CoreML Whisper model downloads, disk inventory, and deletion.
@MainActor
@Observable
final class WhisperModelManager {
    private(set) var downloadedVariants: Set<String> = []
    private(set) var modelFolderPaths: [String: URL] = [:]
    private(set) var diskSizes: [String: String] = [:]
    private(set) var downloadProgress: [String: Double] = [:]
    private(set) var activeDownloads: Set<String> = []
    private(set) var errorMessage: String?

    private let folderDefaultsKey = "vulpes.downloadedModelFolders"

    static var modelsBaseURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("WhisperModels", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    init() {
        refreshLocalModels()
    }

    func isDownloaded(_ variant: String) -> Bool {
        downloadedVariants.contains(variant)
    }

    func localFolderURL(for variant: String) -> URL? {
        modelFolderPaths[variant]
    }

    func refreshLocalModels() {
        var foundFolders: [String: URL] = [:]
        var foundSizes: [String: String] = [:]

        // Restore saved paths first and verify they still exist on disk.
        if let saved = UserDefaults.standard.dictionary(forKey: folderDefaultsKey) as? [String: String] {
            for (variant, path) in saved {
                let url = URL(fileURLWithPath: path)
                if FileManager.default.fileExists(atPath: url.path) {
                    foundFolders[variant] = url
                    foundSizes[variant] = Self.formattedDirectorySize(at: url)
                }
            }
        }

        // Also scan modelsBaseURL for any HuggingFace-cached variant folders.
        let repoRoot = Self.modelsBaseURL
            .appendingPathComponent("models", isDirectory: true)
            .appendingPathComponent("argmaxinc", isDirectory: true)
            .appendingPathComponent("whisperkit-coreml", isDirectory: true)

        if let contents = try? FileManager.default.contentsOfDirectory(
            at: repoRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for url in contents {
                let variant = url.lastPathComponent
                if foundFolders[variant] == nil {
                    foundFolders[variant] = url
                    foundSizes[variant] = Self.formattedDirectorySize(at: url)
                }
            }
        }

        modelFolderPaths = foundFolders
        diskSizes = foundSizes
        downloadedVariants = Set(foundFolders.keys)
    }

    func downloadModel(_ spec: WhisperModelSpec) async {
        guard !activeDownloads.contains(spec.id) else { return }
        errorMessage = nil
        activeDownloads.insert(spec.id)
        downloadProgress[spec.id] = 0.0

        defer {
            activeDownloads.remove(spec.id)
        }

        do {
            let folderURL = try await WhisperKit.download(
                variant: spec.id,
                from: spec.repo,
                downloadBase: Self.modelsBaseURL,
                progressCallback: { [weak self] progress in
                    let fraction = progress.fractionCompleted
                    Task { @MainActor [weak self] in
                        self?.downloadProgress[spec.id] = fraction
                    }
                }
            )

            var saved = (UserDefaults.standard.dictionary(forKey: folderDefaultsKey) as? [String: String]) ?? [:]
            saved[spec.id] = folderURL.path
            UserDefaults.standard.set(saved, forKey: folderDefaultsKey)

            downloadProgress[spec.id] = 1.0
            refreshLocalModels()
        } catch {
            downloadProgress.removeValue(forKey: spec.id)
            errorMessage = "Failed to download \(spec.displayName): \(error.localizedDescription)"
        }
    }

    func deleteModel(_ spec: WhisperModelSpec) {
        errorMessage = nil
        if let folderURL = modelFolderPaths[spec.id] {
            try? FileManager.default.removeItem(at: folderURL)
        }
        var saved = (UserDefaults.standard.dictionary(forKey: folderDefaultsKey) as? [String: String]) ?? [:]
        saved.removeValue(forKey: spec.id)
        UserDefaults.standard.set(saved, forKey: folderDefaultsKey)
        downloadProgress.removeValue(forKey: spec.id)
        refreshLocalModels()
    }

    private static func formattedDirectorySize(at url: URL) -> String {
        let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        )
        var totalBytes: Int64 = 0
        while let fileURL = enumerator?.nextObject() as? URL {
            if let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
               values.isRegularFile == true,
               let size = values.fileSize {
                totalBytes += Int64(size)
            }
        }
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: totalBytes)
    }
}
