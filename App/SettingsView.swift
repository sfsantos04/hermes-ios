import SwiftUI

@MainActor
struct SettingsView: View {
    @EnvironmentObject var store: HermesStore
    @Environment(\.dismiss) private var dismiss
    @State private var urlText = ""
    @State private var keyText = ""
    @State private var status: String?
    @State private var isError = false
    @State private var testing = false
    @State private var confirmDisconnect = false
    @State private var probeText: String?
    @State private var probing = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Servidor") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("URL do gateway")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(Theme.muted)
                        TextField("http://100.x.y.z:8642", text: $urlText)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.system(size: 14, design: .monospaced))
                            .foregroundColor(Theme.text)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Trocar chave da API (opcional)")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(Theme.muted)
                        SecureField("deixe vazio para manter a atual", text: $keyText)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.system(size: 14, design: .monospaced))
                            .foregroundColor(Theme.text)
                    }
                    Button {
                        testAndSave()
                    } label: {
                        HStack {
                            if testing { ProgressView() }
                            Text(testing ? "Testando…" : "Testar e salvar")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(Theme.accent)
                        }
                    }
                    .disabled(testing)
                    if let status {
                        Text(status)
                            .font(.system(size: 12))
                            .foregroundColor(isError ? Theme.danger : Theme.ok)
                    }
                }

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
                    Text("O app fala direto com o gateway (porta 8642), sem o dashboard. Se a lista ou o chat falharem, compare aqui: health responde rápido = gateway ok.")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.muted)
                }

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
                        Text(store.baseURL)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(Theme.muted)
                            .lineLimit(1)
                    }
                    Button("Desconectar e apagar a chave") {
                        confirmDisconnect = true
                    }
                    .foregroundColor(Theme.danger)
                }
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
            .onAppear { urlText = store.baseURL }
            .confirmationDialog("Desconectar deste servidor?",
                                isPresented: $confirmDisconnect,
                                titleVisibility: .visible) {
                Button("Desconectar", role: .destructive) {
                    store.disconnect()
                    dismiss()
                }
                Button("Cancelar", role: .cancel) {}
            } message: {
                Text("A URL e a chave guardada neste aparelho serão apagadas.")
            }
        }
        .preferredColorScheme(.dark)
    }

    private func probe() {
        probing = true
        probeText = nil
        Task {
            probeText = await store.latencyProbe()
            probing = false
        }
    }

    private func testAndSave() {
        testing = true
        status = nil
        Task {
            if keyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if store.updateBaseURL(urlText) {
                    let result = await store.testCurrentConnection(base: urlText)
                    switch result {
                    case .success(let message):
                        status = message
                        isError = false
                    case .failure(let error):
                        status = error.message
                        isError = true
                    }
                } else {
                    status = "URL inválida"
                    isError = true
                }
            } else {
                let result = await store.testConnection(base: urlText, key: keyText)
                switch result {
                case .success(let message):
                    if store.saveConfig(base: urlText, key: keyText) {
                        status = message
                        isError = false
                        keyText = ""
                    } else {
                        status = "Não foi possível salvar a chave no Keychain"
                        isError = true
                    }
                case .failure(let error):
                    status = error.message
                    isError = true
                }
            }
            testing = false
        }
    }
}
