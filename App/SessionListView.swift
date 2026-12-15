import SwiftUI

@MainActor
struct SessionListView: View {
    @EnvironmentObject var store: HermesStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var path: [HermesSession] = []
    @State private var query = ""
    @State private var showSettings = false
    @State private var renameTarget: HermesSession?
    @State private var renameText = ""
    @State private var deleteTarget: HermesSession?
    @State private var creating = false

    private var visible: [HermesSession] {
        SessionFilter.apply(store.sessions, query: query, showCron: store.showCron)
    }

    private var activeLabel: String {
        guard let conn = store.activeConnection else { return "Padrão" }
        let p = conn.profile.trimmingCharacters(in: .whitespacesAndNewlines)
        return p.isEmpty ? conn.label : "\(conn.label) · \(p)"
    }

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                Theme.bg.ignoresSafeArea()
                List {
                    if let err = store.errorText {
                        Text(err)
                            .font(.system(size: 12.5))
                            .foregroundColor(Theme.danger)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                    ForEach(visible) { session in
                        Button {
                            path.append(session)
                        } label: {
                            SessionRow(session: session)
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Theme.bg)
                        .listRowSeparatorTint(Theme.border)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                deleteTarget = session
                            } label: {
                                Label("Apagar", systemImage: "trash")
                            }
                            Button {
                                startRename(session)
                            } label: {
                                Label("Renomear", systemImage: "pencil")
                            }
                            .tint(.blue)
                        }
                        .swipeActions(edge: .leading, allowsFullSwipe: true) {
                            Button {
                                Task { await store.togglePin(session) }
                            } label: {
                                Label(session.pinned == true ? "Desafixar" : "Fixar",
                                      systemImage: session.pinned == true ? "pin.slash" : "pin")
                            }
                            .tint(Theme.accent)
                        }
                    }
                    if store.hasMore {
                        Button {
                            Task { await store.loadMoreSessions() }
                        } label: {
                            HStack {
                                Spacer()
                                if store.loadingMore {
                                    ProgressView().tint(Theme.accent)
                                } else {
                                    Text("Carregar mais")
                                        .font(.system(size: 12.5))
                                        .foregroundColor(Theme.muted)
                                }
                                Spacer()
                            }
                        }
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .refreshable { await store.loadSessions(reset: true) }
                .overlay {
                    if store.sessions.isEmpty && !store.isLoading {
                        emptyState
                    }
                }
            }
            .navigationTitle("Hermes")
            .navigationDestination(for: HermesSession.self) { session in
                ChatView(session: session)
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Menu {
                        ForEach(store.connections) { conn in
                            Button {
                                store.setActiveConnection(conn.id)
                            } label: {
                                HStack {
                                    Text(conn.profile.isEmpty ? conn.label : "\(conn.label) (/p/\(conn.profile))")
                                    if conn.id == store.activeConnectionID {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                        if !store.connections.isEmpty { Divider() }
                        Button {
                            showSettings = true
                        } label: {
                            Label("Gerenciar conexões…", systemImage: "person.2.badge.gearshape")
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "person.2")
                                .font(.system(size: 12))
                            Text(activeLabel)
                                .font(.system(size: 13, weight: .semibold))
                                .lineLimit(1)
                        }
                        .foregroundColor(Theme.accent)
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        newSession()
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .disabled(creating)
                }
            }
            .searchable(text: $query, prompt: "Buscar conversas")
            .sheet(isPresented: $showSettings) {
                SettingsView()
            }
            .task(id: store.activeConnectionID) {
                await store.loadSessions(reset: true)
            }
            .onChange(of: showSettings) { presented in
                if !presented {
                    Task { await store.loadSessions(reset: true) }
                }
            }
            .onChange(of: path.count) { _ in
                if path.isEmpty {
                    Task { await store.loadSessions(reset: true) }
                }
            }
            .onChange(of: scenePhase) { phase in
                if phase == .active && path.isEmpty {
                    Task { await store.loadSessions(reset: true) }
                }
            }
            .alert("Renomear conversa",
                   isPresented: Binding(get: { renameTarget != nil },
                                        set: { if !$0 { renameTarget = nil } })) {
                TextField("Título", text: $renameText)
                Button("Cancelar", role: .cancel) { renameTarget = nil }
                Button("Salvar") {
                    if let target = renameTarget {
                        let newTitle = renameText
                        Task { await store.renameSession(target, title: newTitle) }
                    }
                    renameTarget = nil
                }
            }
            .confirmationDialog("Apagar esta conversa?",
                                isPresented: Binding(get: { deleteTarget != nil },
                                                     set: { if !$0 { deleteTarget = nil } }),
                                titleVisibility: .visible) {
                Button("Apagar", role: .destructive) {
                    if let target = deleteTarget {
                        Task { await store.deleteSession(target) }
                    }
                    deleteTarget = nil
                }
                Button("Cancelar", role: .cancel) { deleteTarget = nil }
            } message: {
                Text("A conversa é removida do histórico do servidor. Não dá para desfazer.")
            }
        }
        .preferredColorScheme(.dark)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "bubble.left.and.bubble.right")
                .font(.system(size: 30))
                .foregroundColor(Theme.muted)
            Text("Nenhuma conversa")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(Theme.text)
            Text("Toque em escrever para começar, ou puxe para atualizar.")
                .font(.system(size: 12.5))
                .foregroundColor(Theme.muted)
            if !store.showCron {
                Text("Sessões de cron estão ocultas em Ajustes.")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.muted)
            }
        }
        .padding(30)
    }

    private func startRename(_ session: HermesSession) {
        renameText = session.title ?? ""
        renameTarget = session
    }

    private func newSession() {
        guard !creating else { return }
        creating = true
        Task {
            if let session = await store.createSession() {
                path.append(session)
            }
            creating = false
        }
    }
}

struct SessionRow: View {
    let session: HermesSession

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if session.pinned == true {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 10))
                        .foregroundColor(Theme.accent)
                }
                Text(session.displayTitle)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Theme.text)
                    .lineLimit(1)
                if session.isCron {
                    Text("cron")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(Theme.muted)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Theme.panelHi)
                        .clipShape(Capsule())
                }
            }
            if let preview = session.preview, !preview.isEmpty, preview != session.title {
                Text(preview.replacingOccurrences(of: "\n", with: " "))
                    .font(.system(size: 12.5))
                    .foregroundColor(Theme.muted)
                    .lineLimit(2)
            }
            HStack(spacing: 6) {
                Text("\(session.messageCount ?? 0) msgs")
                Text("·")
                Text(HermesFormat.relativeTime(session.activityTime))
                if let model = session.model, !model.isEmpty {
                    Text("·")
                    Text(model).lineLimit(1)
                }
                if let cost = session.estimatedCostUsd, cost > 0 {
                    Text("·")
                    Text(HermesFormat.cost(cost))
                }
            }
            .font(.system(size: 10.5, design: .monospaced))
            .foregroundColor(Theme.muted)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}
