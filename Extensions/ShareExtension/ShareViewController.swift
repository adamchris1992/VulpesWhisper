import UIKit
import UniformTypeIdentifiers

/// Share Extension view controller that stages shared audio/video into the App Group container
/// and opens `vulpeswhisper://import?file=<filename>` in the main app.
@MainActor
final class ShareViewController: UIViewController {
    private let appGroupIdentifier = "group.com.kit.VulpesWhisper"
    private var hasProcessedShare = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 9 / 255, green: 9 / 255, blue: 11 / 255, alpha: 1.0)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !hasProcessedShare else { return }
        hasProcessedShare = true
        handleIncomingShare()
    }

    private func handleIncomingShare() {
        guard let items = extensionContext?.inputItems as? [NSExtensionItem] else {
            finishExtension()
            return
        }

        let supportedIdentifiers = [
            UTType.audio.identifier,
            UTType.movie.identifier,
            UTType.fileURL.identifier
        ]

        for item in items {
            guard let attachments = item.attachments else { continue }
            for provider in attachments {
                for typeIdentifier in supportedIdentifiers where provider.hasItemConformingToTypeIdentifier(typeIdentifier) {
                    loadAndStageFile(from: provider, typeIdentifier: typeIdentifier)
                    return
                }
            }
        }

        finishExtension()
    }

    private func loadAndStageFile(from provider: NSItemProvider, typeIdentifier: String) {
        provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { [weak self] tempURL, _ in
            guard let tempURL, let self else {
                Task { @MainActor [weak self] in
                    self?.finishExtension()
                }
                return
            }

            let stagedFilename = self.stageToSharedInbox(from: tempURL)
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let stagedFilename {
                    self.openMainApp(withFilename: stagedFilename)
                }
                self.finishExtension()
            }
        }
    }

    nonisolated private func stageToSharedInbox(from sourceURL: URL) -> String? {
        guard let containerURL = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupIdentifier
        ) else {
            return nil
        }

        let inbox = containerURL.appendingPathComponent("SharedInbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)

        let ext = sourceURL.pathExtension.isEmpty ? "m4a" : sourceURL.pathExtension
        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        let sanitizedBase = baseName
            .replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "_", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        let filename = "\(UUID().uuidString)_\(sanitizedBase.isEmpty ? "shared" : sanitizedBase).\(ext)"
        let destinationURL = inbox.appendingPathComponent(filename)

        do {
            if FileManager.default.fileExists(atPath: destinationURL.path) {
                try FileManager.default.removeItem(at: destinationURL)
            }
            try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
            return filename
        } catch {
            return nil
        }
    }

    private func openMainApp(withFilename filename: String) {
        var components = URLComponents()
        components.scheme = "vulpeswhisper"
        components.host = "import"
        components.queryItems = [URLQueryItem(name: "file", value: filename)]
        guard let url = components.url else { return }

        var responder: UIResponder? = self
        while let current = responder {
            if let application = current as? UIApplication {
                application.open(url, options: [:], completionHandler: nil)
                return
            }
            responder = current.next
        }
    }

    private func finishExtension() {
        extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
    }
}
