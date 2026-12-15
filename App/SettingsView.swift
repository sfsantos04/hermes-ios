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
    @State private var profileText = ""
    @State private var profileKeyText = ""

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

                Section("Perfil") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Perfil do Hermes (vazio = padrão)")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(Theme.muted)
                        TextField("ex.: deekseek", text: $profileText)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.system(size: 14, design: .monospaced))
                            .foregroundColor(Theme.text)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Chave do perfil (API_SERVER_KEY do .env do perfil)")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(Theme.muted)
                        SecureField("deixe vazio para manter a atual", text: $profileKeyText)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.system(size: 14, design: .monospaced))
                            .foregroundColor(Theme.text)
                    }
                    Text("Com perfil preenchido, as requisições vão para /p/<perfil>/ usando a chave do próprio perfil. As conversas mudam conforme o perfil.")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.muted)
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
                        Text(store.requestBase)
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
            .onAppear {
                urlText = store.baseURL
                profileText = store.profileName
            }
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
            let prof = profileText.trimmingCharacters(in: .whitespacesAndNewlines)
            let newApiKey = keyText.trimmingCharacters(in: .whitespacesAndNewlines)
            let newProfileKey = profileKeyText.trimmingCharacters(in: .whitespacesAndNewlines)

            guard let rootBase = HermesEndpoint.normalizedBase(urlText) else {
                status = "URL inválida"
                isError = true
                testing = false
                return
            }
            let testBase = prof.isEmpty ? rootBase : rootBase + "/p/" + prof
            let keyForTest: String
            if !newProfileKey.isEmpty {
                keyForTest = newProfileKey
            } else if !prof.isEmpty {
                keyForTest = store.currentProfileKey()
            } else if !newApiKey.isEmpty {
                keyForTest = newApiKey
            } else {
                keyForTest = store.currentApiKey()
            }
            guard !keyForTest.isEmpty else {
                status = prof.isEmpty ? "Informe a chave da API" : "Informe a chave do perfil \(prof)"
                isError = true
                testing = false
                return
            }

            let result = await store.testConnection(base: testBase, key: keyForTest)
            switch result {
            case .success(let message):
                let savedProfile = store.saveProfile(name: prof, key: newProfileKey)
                let savedBase = store.saveBaseAndApiKey(base: rootBase, key: newApiKey)
                if savedProfile && savedBase {
                    status = message + (prof.isEmpty ? "" : " · perfil \(prof)")
                    isError = false
                    keyText = ""
                    profileKeyText = ""
                } else {
                    status = "Não foi possível salvar no Keychain (chave do perfil ausente?)"
                    isError = true
                }
            case .failure(let error):
                status = error.message
                isError = true
            }
            testing = false
        }
    }
}
