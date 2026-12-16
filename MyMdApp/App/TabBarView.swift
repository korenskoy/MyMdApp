import AppKit
import SwiftUI

struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
    }

    func makeNSView(context: Context) -> DragView {
        DragView()
    }

    func updateNSView(_ nsView: DragView, context: Context) {}
}

struct TabBarView: View {
    @ObservedObject var session: WindowSession
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var theme: ThemeManager
    @State private var hoverAdd = false
    @State private var hoverTheme = false

    var body: some View {
        let palette = theme.palette
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(session.tabs) { doc in
                        TabItemView(
                            doc: doc,
                            sessionID: session.id,
                            isActive: session.selectedTabID == doc.id,
                            onSelect: { session.select(doc) },
                            onClose: { WindowManager.shared.closeTab(doc, in: session) },
                            onDragEndedOutside: { screenPoint in
                                WindowManager.shared.handleTabDragEnded(docID: doc.id, sessionID: session.id, at: screenPoint)
                            },
                            onDropTab: { data in
                                guard let ids = TabDragPayloadCoder.decode(data) else { return }
                                WindowManager.shared.moveTab(docID: ids.docID, fromSessionID: ids.sessionID, to: session)
                            }
                        )
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                WindowManager.shared.newDocument(in: session)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(palette.secondaryTextColor)
                    .frame(width: 26, height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(hoverAdd ? palette.accentSoftColor : Color.clear)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hoverAdd = $0 }
            .help(L10n.t("menu.newTab"))
            .padding(.leading, 3)
            .padding(.trailing, 8)

            modeToggle(palette)

            Button {
                ThemeManager.shared.toggleLightDark()
            } label: {
                Image(systemName: palette.isDark ? "sun.max" : "moon")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(palette.secondaryTextColor)
                    .frame(width: 28, height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(hoverTheme ? palette.accentSoftColor : Color.clear)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hoverTheme = $0 }
            .help(L10n.t("menu.toggleTheme"))
            .padding(.leading, 6)
        }
        .padding(.leading, 80)
        .padding(.trailing, 10)
        .frame(height: 38)
        .background(palette.surfaceColor)
        .background(
            TabBarDropTarget { data in
                guard let ids = TabDragPayloadCoder.decode(data) else { return }
                WindowManager.shared.moveTab(docID: ids.docID, fromSessionID: ids.sessionID, to: session)
            }
        )
        .background(WindowDragArea())
        .overlay(alignment: .bottom) {
            Rectangle().fill(palette.borderColor).frame(height: 1)
        }
    }

    private func modeToggle(_ palette: Palette) -> some View {
        HStack(spacing: 2) {
            modeButton(.source, icon: "chevron.left.forwardslash.chevron.right", title: L10n.t("toolbar.source"), palette: palette)
            modeButton(.split, icon: "rectangle.split.2x1", title: L10n.t("toolbar.split"), palette: palette)
            modeButton(.wysiwyg, icon: "eye", title: L10n.t("toolbar.wysiwyg"), palette: palette)
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(palette.backgroundColor.opacity(0.75))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .strokeBorder(palette.borderColor, lineWidth: 1)
        )
    }

    private func modeButton(_ mode: ViewMode, icon: String, title: String, palette: Palette) -> some View {
        let selected = settings.viewMode == mode
        return Button {
            settings.viewMode = mode
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
            }
            .foregroundStyle(selected ? palette.accentColor : palette.secondaryTextColor)
            .padding(.horizontal, 9)
            .frame(height: 22)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(selected ? palette.accentSoftColor : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
    }
}

struct TabItemView: View {
    @ObservedObject var doc: MarkdownDocument
    let sessionID: UUID
    let isActive: Bool
    let onSelect: () -> Void
    let onClose: () -> Void
    let onDragEndedOutside: (NSPoint) -> Void
    let onDropTab: (Data) -> Void

    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var theme: ThemeManager
    @State private var hovered = false
    @State private var hoveredClose = false

    var body: some View {
        let palette = theme.palette
        HStack(spacing: 5) {
            HStack(spacing: 6) {
                if doc.isDirty {
                    Circle()
                        .fill(palette.accentColor)
                        .frame(width: 6, height: 6)
                }
                Text(doc.displayName)
                    .font(.system(size: 12.5, weight: isActive ? .semibold : .regular))
                    .foregroundStyle(isActive ? palette.textColor : palette.secondaryTextColor)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .overlay {
                TabDragOverlay(
                    payload: TabDragPayloadCoder.encode(docID: doc.id, sessionID: sessionID),
                    makeDragImage: { TabDragImage.make(title: doc.displayName) },
                    onTap: onSelect,
                    onDropData: onDropTab,
                    onDragEnded: onDragEndedOutside
                )
            }

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(hoveredClose ? palette.textColor : palette.secondaryTextColor)
                    .frame(width: 17, height: 17)
                    .background(
                        RoundedRectangle(cornerRadius: 4)
                            .fill(hoveredClose ? palette.accentSoftColor : Color.clear)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { inside in hoveredClose = inside }
            .help(L10n.t("menu.closeTab"))
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .frame(width: tabWidth, height: 38)
        .background(
            isActive ? palette.backgroundColor : (hovered ? palette.accentSoftColor.opacity(0.35) : Color.clear)
        )
        .overlay(alignment: .top) {
            if isActive {
                Rectangle().fill(palette.accentColor).frame(height: 2)
            }
        }
        .overlay(alignment: .trailing) {
            if !isActive {
                Rectangle().fill(palette.borderColor).frame(width: 1, height: 16)
            }
        }
        .onHover { inside in hovered = inside }
        .help(doc.fileURL?.path ?? doc.displayName)
    }

    private var tabWidth: CGFloat {
        let title = doc.displayName as NSString
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12.5, weight: .semibold)]
        let measured = title.size(withAttributes: attributes).width
        return min(210, max(112, ceil(measured) + 62))
    }
}
