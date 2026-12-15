import SwiftUI

@MainActor
struct SettingsView: View {
    @EnvironmentObject var store: HermesStore
    @Environment(\.dismiss) private var dismiss

    @State private var editingID: UUID?
    @State private var labelText = ""
    @State private var urlText = ""
    @State private var profileText = ""
    @State private var keyText = ""
    @State private var status: String?
    @State private var isError = false
    @State private var testing = false
    @State private var probeText: String?
    @State private var probing = false
    @State private var deleteTarget: HermesConnection?

    var body: some View {
        NavigationStack {
            Form {
                connectionsSection
                editorSection
                conversationsSection
                diagnosticsSection
                aboutSection
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
            .navigationTitle("Ajustes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Fechar") { dismiss() }
                        .foregroundColor(Theme.accent)
                }
            }
            .confirmationDialog("Apagar esta conexão?",
                                isPresented: Binding(get: { deleteTarget != nil },
                                                     set: { if !$0 { deleteTarget = nil } }),
                                titleVisibility: .visible) {
                Button("Apagar", role: .destructive) {
                    if let target = deleteTarget {
                        if editingID == target.id { resetForm() }
                        store.deleteConnection(target.id)
                    }
                    deleteTarget = nil
                }
                Button("Cancelar", role: .cancel) { deleteTarget = nil }
            } message: {
                Text("A chave guardada no Keychain desta conexão será apagada.")
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Sections

    private var connectionsSection: some View {
        Section("Conexões") {
            if store.connections.isEmpty {
                Text("Nenhuma conexão configurada.")
                    .font(.system(size: 13))
                    .foregroundColor(Theme.muted)
            }
            ForEach(store.connections) { conn in
                Button {
                    store.setActiveConnection(conn.id)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: conn.id == store.activeConnectionID ? "checkmark.circle.fill" : "circle")
                            .foregroundColor(conn.id == store.activeConnectionID ? Theme.accent : Theme.muted)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(conn.label)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(Theme.text)
                            Text(conn.displayBase)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundColor(Theme.muted)
                                .lineLimit(1)
                            if !conn.profile.isEmpty {
                                Text("Perfil \(conn.profile) · prefixo /p/\(conn.profile) · chave do próprio perfil")
                                    .font(.system(size: 10.5))
                                    .foregroundColor(Theme.muted)
                            }
                        }
                        Spacer()
                        Button {
                            startEditing(conn)
                        } label: {
                            Image(systemName: "pencil")
                                .foregroundColor(Theme.accent)
                        }
                        .buttonStyle(.plain)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button {
                        startEditing(conn)
                    } label: {
                        Label("Editar", systemImage: "pencil")
                    }
                    Button(role: .destructive) {
                        deleteTarget = conn
                    } label: {
                        Label("Apagar conexão", systemImage: "trash")
                    }
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(role: .destructive) {
                        deleteTarget = conn
                    } label: {
                        Label("Apagar", systemImage: "trash")
                    }
                }
            }
        }
    }

    private var editorSection: some View {
        Section(editingID == nil ? "Adicionar conexão / perfil" : "Editar conexão") {
            field("Nome", placeholder: "Padrão, deekseek…", text: $labelText, secure: false, url: false)
            field("URL do gateway (sem /p/)", placeholder: "http://100.x.y.z:8642", text: $urlText, secure: false, url: true)
            field("Perfil (vazio = perfil padrão)", placeholder: "ex.: deekseek", text: $profileText, secure: false, url: false)
            field("Chave (API_SERVER_KEY do gateway ou do perfil)", placeholder: editingID == nil ? "cole a chave" : "deixe vazio para manter", text: $keyText, secure: true, url: false)
            Button {
                save()
            } label: {
                HStack {
                    if testing { ProgressView() }
                    Text(testing ? "Testando…" : (editingID == nil ? "Testar e adicionar" : "Testar e salvar alterações"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(Theme.accent)
                }
            }
            .disabled(testing)
            if editingID != nil {
                Button("Cancelar edição") { resetForm() }
                    .foregroundColor(Theme.muted)
            }
            if let status {
                Text(status)
                    .font(.system(size: 12))
                    .foregroundColor(isError ? Theme.danger : Theme.ok)
            }
            Text("Para um perfil, use a chave API_SERVER_KEY definida no .env do próprio perfil: o gateway é fail-closed e sem chave no perfil o prefixo /p/<perfil>/ responde 401. O app fala direto com o gateway (8642), com /p/<perfil> quando há perfil.")
                .font(.system(size: 11))
                .foregroundColor(Theme.muted)
        }
    }

    private var conversationsSection: some View {
        Section("Lista de conversas") {
            Toggle(isOn: Binding(get: { store.showCron }, set: { store.setShowCron($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Mostrar sessões de cron")
                        .font(.system(size: 14))
                        .foregroundColor(Theme.text)
                    Text("Desligado, a lista esconde execuções agendadas.")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.muted)
                }
            }
            .tint(Theme.accent)
        }
    }

    private var diagnosticsSection: some View {
        Section("Diagnóstico") {
            Button {
                probe()
            } label: {
                HStack {
                    if probing { ProgressView() }
                    Text(probing ? "Medindo…" : "Medir latência do gateway")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(Theme.accent)
                }
            }
            .disabled(probing)
            if let probeText {
                Text(probeText)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundColor(Theme.muted)
                    .textSelection(.enabled)
            }
            Text("O app fala direto com o gateway (porta 8642), sem o dashboard. health responde rápido = gateway ok.")
                .font(.system(size: 11))
                .foregroundColor(Theme.muted)
        }
    }

    private var aboutSection: some View {
        Section("Sobre") {
            HStack {
                Text("Versão")
                Spacer()
                Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?")
                    .foregroundColor(Theme.muted)
            }
            HStack {
                Text("Servidor")
                Spacer()
                Text(store.requestBase)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(Theme.muted)
                    .lineLimit(1)
            }
        }
    }

    // MARK: - Fields

    private func field(_ title: String, placeholder: String, text: Binding<String>,
                       secure: Bool, url: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(Theme.muted)
            if secure {
                SecureField(placeholder, text: text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(size: 14, design: .monospaced))
                    .foregroundColor(Theme.text)
            } else {
                TextField(placeholder, text: text)
                    .keyboardType(url ? .URL : .default)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(size: 14, design: .monospaced))
                    .foregroundColor(Theme.text)
            }
        }
    }

    // MARK: - Actions

    private func startEditing(_ conn: HermesConnection) {
        editingID = conn.id
        labelText = conn.label
        urlText = conn.baseURL
        profileText = conn.profile
        keyText = ""
        status = nil
    }

    private func resetForm() {
        editingID = nil
        labelText = ""
        urlText = ""
        profileText = ""
        keyText = ""
        status = nil
    }

    private func save() {
        testing = true
        status = nil
        Task {
            let result = await store.saveConnection(id: editingID, label: labelText,
                                                     base: urlText, profile: profileText, key: keyText)
            switch result {
            case .success(let conn):
                let suffix = conn.profile.isEmpty ? "" : " · perfil \(conn.profile)"
                isError = false
                resetForm()
                status = "Conectado e salvo\(suffix)."
                if conn.id == store.activeConnectionID {
                    await store.loadSessions(reset: true)
                }
            case .failure(let error):
                status = error.message
                isError = true
            }
            testing = false
        }
    }

    private func probe() {
        probing = true
        probeText = nil
        Task {
            probeText = await store.latencyProbe()
            probing = false
        }
    }
}
