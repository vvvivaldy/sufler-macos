import SwiftUI

struct ContentView: View {
    @ObservedObject var store: SessionStore

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(store: store)
            Divider()
            Group {
                switch store.section {
                case .start: SessionView(store: store)
                case .materials: LibraryView(store: store)
                case .panel: LayoutView(store: store)
                case .history: HistoryView(store: store)
                case .connection: ConnectionView(store: store)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .windowBackgroundColor))
        }
        .tint(Color.pine)
        .frame(minWidth: 875, minHeight: 605)
        .ignoresSafeArea(.container, edges: .top)
        .disabled(store.checkingForUpdates)
        .modifier(ScreenSheet(display: store.display, sendImages: store.prefs.sendImages))
        .sheet(isPresented: $store.showingPermissions) {
            PermissionsView(store: store).interactiveDismissDisabled()
        }
        .alert("Суфлёр", isPresented: Binding(get: { store.notice != nil }, set: { if !$0 { store.notice = nil } })) {
            Button("Закрыть") { store.notice = nil }
        } message: {
            Text(store.notice ?? "")
        }
    }
}

private struct Sidebar: View {
    @ObservedObject var store: SessionStore
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 40, height: 40)
                Text("Суфлёр").font(.system(size: 21, weight: .bold, design: .rounded))
            }.padding(.bottom, 21).padding(.leading, 4)
            ForEach(SectionID.allCases) { section in
                let selected = section == store.section
                Button {
                    if store.previewing && section != .panel { store.hidePreview() }
                    store.section = section
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: section.symbol).frame(width: 21)
                        Text(section.rawValue)
                        Spacer(minLength: 0)
                        if section == .start && store.active { StatusDot(color: .orange) }
                        if section == .history && !store.history.isEmpty {
                            Text("\(store.history.count)").foregroundStyle(.secondary).font(.caption.monospacedDigit())
                        }
                    }
                    .font(.system(size: 14, weight: selected ? .semibold : .medium))
                    .padding(.horizontal, 12).frame(height: 38)
                    .foregroundStyle(selected ? Color.sea : .primary)
                    .background(
                        selected ? Color.sea.opacity(0.12) : .clear,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            Spacer()
            if store.active {
                Button {
                    store.stop()
                } label: {
                    Label("Остановить", systemImage: "stop.fill").frame(maxWidth: .infinity)
                }.buttonStyle(ActionStyle(featured: true, destructive: true)).disabled(
                    store.phase == .preparing || store.phase == .finishing)
            } else {
                UpdateButton(store: store)
            }
            Divider().padding(.vertical, 12)
            Button {
                store.section = .connection
            } label: {
                HStack(spacing: 7) {
                    StatusDot(color: store.connected ? .green : .orange)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(store.busyConnecting ? "Подключение…" : (store.connected ? store.prefs.providerName : "Нет подключения")).lineLimit(1)
                            .font(.system(size: 13, weight: .semibold))
                        Text(store.selectedModel?.name ?? "Выбрать сервис").font(.system(size: 11)).foregroundStyle(
                            .secondary
                        ).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).padding(.horizontal, 7)
        }.padding(.horizontal, 15).padding(.top, 47).padding(.bottom, 25).frame(width: 210)
            .frame(maxHeight: .infinity).background(.thinMaterial)
    }
}

struct UpdateButton: View {
    @ObservedObject var store: SessionStore
    @ObservedObject private var shelf: MaterialShelf
    let inMenu: Bool

    init(store: SessionStore, inMenu: Bool = false) {
        self.store = store
        self.shelf = store.shelf
        self.inMenu = inMenu
    }

    var body: some View {
        let title = store.checkingForUpdates ? "Обновление…" : "Проверить обновления"
        Group {
            if inMenu {
                Button(title, action: store.checkForUpdates)
            } else {
                Button(action: store.checkForUpdates) {
                    HStack(spacing: 7) {
                        Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(Color.sea)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.9)
                            Text("Версия \(SuflerVersion.current)").font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 5).frame(height: 38)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(store.canCheckForUpdates ? "Проверить последнюю версию на GitHub" : "Сначала завершите текущую операцию")
            }
        }
        .disabled(!store.canCheckForUpdates)
    }
}
