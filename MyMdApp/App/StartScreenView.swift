import SwiftUI

struct StartScreenView: View {
    @ObservedObject var session: WindowSession
    @ObservedObject var recents = RecentFilesStore.shared
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var theme: ThemeManager
    @State private var hoveredPath: String?

    var body: some View {
        let palette = theme.palette
        ZStack {
            palette.backgroundColor.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 24)

                VStack(alignment: .leading, spacing: 8) {
                    Text("MyMdApp")
                        .font(.system(size: 34, weight: .bold))
                        .foregroundStyle(palette.textColor)
                        .tracking(-0.5)
                    Text(L10n.t("start.subtitle"))
                        .font(.system(size: 14))
                        .foregroundStyle(palette.secondaryTextColor)
                }

                HStack(spacing: 10) {
                    Button {
                        WindowManager.shared.openFilePanel()
                    } label: {
                        Label(L10n.t("start.openFile"), systemImage: "folder")
                    }
                    .buttonStyle(AccentButtonStyle(palette: palette))

                    Button {
                        WindowManager.shared.newDocument(in: session)
                    } label: {
                        Label(L10n.t("start.newDocument"), systemImage: "plus")
                    }
                    .buttonStyle(SecondaryButtonStyle(palette: palette))
                }
                .padding(.top, 22)

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "clock")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(L10n.t("start.recent").uppercased())
                            .font(.system(size: 10.5, weight: .semibold))
                            .tracking(0.8)
                    }
                    .foregroundStyle(palette.secondaryTextColor)

                    if recents.items.isEmpty {
                        emptyRecentView(palette: palette)
                    } else {
                        recentListView(palette: palette)
                    }
                }
                .padding(.top, 30)

                Spacer(minLength: 24)

                HStack(spacing: 20) {
                    hintChip(keys: "⌘O", title: L10n.t("start.hintOpen"), palette: palette)
                    hintChip(keys: "⌘T", title: L10n.t("start.hintNew"), palette: palette)
                    hintChip(keys: "⌥⌘L", title: L10n.t("start.hintWrap"), palette: palette)
                }
                .padding(.bottom, 8)
            }
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 44)
            .padding(.top, 38)
            .padding(.bottom, 28)
        }
    }

    private func emptyRecentView(palette: Palette) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.down.doc")
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(palette.secondaryTextColor)
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.t("start.noRecent"))
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(palette.textColor)
                Text(L10n.t("start.dropHint"))
                    .font(.system(size: 12))
                    .foregroundStyle(palette.secondaryTextColor)
            }
            Spacer()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 22)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(palette.surfaceColor.opacity(0.6))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(palette.borderColor, style: StrokeStyle(lineWidth: 1, dash: [6, 4]))
        )
    }

    private func recentListView(palette: Palette) -> some View {
        VStack(spacing: 1) {
            ForEach(Array(recents.items.prefix(8)), id: \.path) { item in
                Button {
                    openRecent(item)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "doc.text")
                            .font(.system(size: 14))
                            .foregroundStyle(palette.accentColor)
                            .frame(width: 22, height: 22)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.name)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(palette.textColor)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text(item.directory)
                                .font(.system(size: 11))
                                .foregroundStyle(palette.secondaryTextColor)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(palette.secondaryTextColor)
                            .opacity(hoveredPath == item.path ? 1 : 0.25)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .contentShape(Rectangle())
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(hoveredPath == item.path ? palette.accentSoftColor : Color.clear)
                    )
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    hoveredPath = inside ? item.path : (hoveredPath == item.path ? nil : hoveredPath)
                }
            }
        }
        .padding(5)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(palette.surfaceColor.opacity(0.65))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(palette.borderColor, lineWidth: 1)
        )
    }

    private func hintChip(keys: String, title: String, palette: Palette) -> some View {
        HStack(spacing: 6) {
            Text(keys)
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(palette.textColor)
                .padding(.horizontal, 6)
                .padding(.vertical, 2.5)
                .background(
                    RoundedRectangle(cornerRadius: 4)
                        .fill(palette.surfaceColor)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(palette.borderColor, lineWidth: 1)
                )
            Text(title)
                .font(.system(size: 11.5))
                .foregroundStyle(palette.secondaryTextColor)
        }
    }

    private func openRecent(_ item: RecentFile) {
        guard FileManager.default.fileExists(atPath: item.path) else {
            recents.remove(item.url)
            return
        }
        WindowManager.shared.openFiles([item.url], preferredWindow: session.windowController)
    }
}

struct AccentButtonStyle: ButtonStyle {
    let palette: Palette

    func makeBody(configuration: Configuration) -> some View {
        let foreground: Color = palette.accent.luminance > 0.62 ? Color.black.opacity(0.85) : Color.white
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(foreground)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(palette.accentColor.opacity(configuration.isPressed ? 0.8 : 1))
            )
            .contentShape(Rectangle())
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    let palette: Palette

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(palette.textColor)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(palette.surfaceColor.opacity(configuration.isPressed ? 1 : 0.75))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(palette.borderColor, lineWidth: 1)
            )
            .contentShape(Rectangle())
    }
}
