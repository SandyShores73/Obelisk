import AppKit
import Observation
import UniformTypeIdentifiers

/// A separately installed Apple application owns its own sign-in and game data.
/// Never send it the Epic account's Windows launch arguments or credentials.
@MainActor
@Observable
final class LocalFortnite {
    static let shared = LocalFortnite()
    static let libraryID = epicLibraryID(namespace: "fn", appName: "Fortnite")
    private static let pathKey = "fortnite.localApplication"
    private let defaults: UserDefaults
    private(set) var application: URL?
    private(set) var isOpening = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let url = defaults.url(forKey: Self.pathKey), Self.isGame(url) {
            application = url
        }
    }

    static func matches(_ store: SessionStorefront, id: String) -> Bool {
        store == .epic && id == libraryID
    }

    /// Recognize the game executable in a Mac bundle or an iOS app wrapper.
    /// An app named Fortnite.app alone could just be an installer or shortcut.
    static func isGame(_ url: URL) -> Bool {
        guard url.isFileURL, url.pathExtension.lowercased() == "app" else { return false }
        let root = url.resolvingSymlinksInPath().standardizedFileURL
        let wrapped = root.appending(path: "Wrapper/FortniteClient-IOS-Shipping.app")
        for candidate in [root, wrapped] {
            guard let bundle = Bundle(url: candidate),
                  let executable = bundle.executableURL?.resolvingSymlinksInPath().standardizedFileURL,
                  executable.path.hasPrefix(root.path + "/"),
                  ["FortniteClient-IOS-Shipping", "FortniteClient-Mac-Shipping"]
                    .contains(executable.lastPathComponent),
                  FileManager.default.isExecutableFile(atPath: executable.path) else { continue }
            return true
        }
        return false
    }

    var title: String {
        L10n.string(application == nil ? "ui.fortnite.open" : "ui.fortnite.play")
    }

    func action(in place: GameActionPlace) -> GameAction {
        GameAction(kind: .launch, title: title, isAvailable: !isOpening, launches: true,
                   place: place, perform: { self.open() })
    }

    func open(choose: Bool = false) {
        guard !isOpening else { return }
        isOpening = true
        Task {
            defer { isOpening = false }
            if let application, !Self.isGame(application) {
                self.application = nil
                defaults.removeObject(forKey: Self.pathKey)
            }
            let target: URL
            if !choose, let application {
                target = application
            } else {
                let panel = NSOpenPanel()
                panel.title = L10n.string("ui.fortnite.choose")
                panel.message = L10n.string("ui.fortnite.explanation")
                panel.allowedContentTypes = [.applicationBundle]
                panel.directoryURL = application?.deletingLastPathComponent() ?? .applicationDirectory
                guard await panel.begin() == .OK, let picked = panel.url else { return }
                target = picked
            }
            do {
                try await launch(target) { url in
                    _ = try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
                }
            } catch {
                let alert = NSAlert()
                alert.messageText = L10n.string("ui.fortnite.launchFailed")
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
        }
    }

    func launch(_ url: URL, using openApplication: (URL) async throws -> Void) async throws {
        guard Self.isGame(url) else {
            throw NSError(domain: AppIdentity.storageIdentifier, code: 1,
                          userInfo: [NSLocalizedDescriptionKey: L10n.string("ui.fortnite.invalid")])
        }
        try await openApplication(url)
        defaults.set(url, forKey: Self.pathKey)
        application = url
    }
}
