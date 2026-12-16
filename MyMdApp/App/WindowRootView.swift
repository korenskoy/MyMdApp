import SwiftUI
import UniformTypeIdentifiers

struct WindowRootView: View {
    @ObservedObject var session: WindowSession
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var theme: ThemeManager
    @State private var isDropTargeted = false

    var body: some View {
        ZStack {
            theme.palette.backgroundColor.ignoresSafeArea()

            if session.tabs.isEmpty {
                StartScreenView(session: session)
            } else {
                VStack(spacing: 0) {
                    TabBarView(session: session)
                    if let doc = session.activeDocument {
                        DocumentView(doc: doc, session: session)
                            .id(doc.id)
                    }
                }
            }

            if isDropTargeted {
                dropOverlay
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers)
        }
    }

    private var dropOverlay: some View {
        ZStack {
            theme.palette.backgroundColor.opacity(0.82)
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(theme.palette.accentColor, style: StrokeStyle(lineWidth: 2, dash: [8, 5]))
                .padding(18)
            VStack(spacing: 10) {
                Image(systemName: "arrow.down.doc")
                    .font(.system(size: 30, weight: .medium))
                    .foregroundStyle(theme.palette.accentColor)
                Text(L10n.t("start.dropHint"))
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(theme.palette.textColor)
            }
        }
        .allowsHitTesting(false)
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [URL] = []

        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            group.enter()
            provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                defer { group.leave() }
                guard let data else { return }
                var url: URL?
                if let decoded = URL(dataRepresentation: data, relativeTo: nil), decoded.isFileURL {
                    url = decoded
                } else if let string = String(data: data, encoding: .utf8) {
                    url = URL(string: string.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                if let url, url.isFileURL {
                    lock.lock()
                    urls.append(url)
                    lock.unlock()
                }
            }
        }

        group.notify(queue: .main) {
            let files = urls
            guard !files.isEmpty else { return }
            WindowManager.shared.openFiles(files, preferredWindow: session.windowController)
        }
        return true
    }
}
