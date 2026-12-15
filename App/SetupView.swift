import SwiftUI

@MainActor
struct SetupView: View {
    @EnvironmentObject var store: HermesStore
    @State private var urlText = ""
    @State private var keyText = ""
    @State private var testing = false
    @State private var status: String?
    @State private var isError = false

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    fields
                    connectButton
                    if let status {
                        Text(status)
                            .font(.system(size: 12.5))
                            .foregroundColor(isError ? Theme.danger : Theme.ok)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    helpText
                }
                .padding(22)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "bolt.horizontal.circle.fill")
                    .font(.system(size: 30))
                    .foregroundColor(Theme.accent)
                Text("Hermes")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundColor(Theme.text)
            }
            Text("Cliente nativo para o seu Hermes Agent.")
                .font(.system(size: 14))
                .foregroundColor(Theme.muted)
        }
        .padding(.top, 28)
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("URL DO SERVIDOR")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(Theme.muted)
                TextField("http://100.x.y.z:8642", text: $urlText)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(size: 15, design: .monospaced))
                    .foregroundColor(Theme.text)
                    .padding(12)
                    .background(Theme.panel)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.border, lineWidth: 1))
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("CHAVE DA API")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(Theme.muted)
                SecureField("API_SERVER_KEY", text: $keyText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(size: 15, design: .monospaced))
                    .foregroundColor(Theme.text)
                    .padding(12)
                    .background(Theme.panel)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.border, lineWidth: 1))
            }
        }
        .padding(16)
        .background(Theme.panel.opacity(0.6))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.border, lineWidth: 1))
    }

    private var connectButton: some View {
        Button {
            connect()
        } label: {
            HStack {
                Spacer()
                if testing {
                    ProgressView().tint(Theme.bg)
                } else {
                    Text("Conectar")
                        .font(.system(size: 16, weight: .semibold))
                }
                Spacer()
            }
            .foregroundColor(Theme.bg)
            .padding(.vertical, 14)
            .background(Theme.accent)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(testing || urlText.trimmingCharacters(in: .whitespaces).isEmpty || keyText.isEmpty)
        .opacity((testing || urlText.trimmingCharacters(in: .whitespaces).isEmpty || keyText.isEmpty) ? 0.5 : 1)
    }

    private var helpText: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Como conectar")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(Theme.text)
            Text("• Use o endereço do gateway API do Hermes (porta 8642), alcançável pelo iPhone — por exemplo o IP do Tailscale do servidor.")
            Text("• A chave é o valor de API_SERVER_KEY no .env do Hermes no servidor.")
            Text("• A chave fica guardada no Keychain e sobrevive às atualizações do app.")
        }
        .font(.system(size: 12))
        .foregroundColor(Theme.muted)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func connect() {
        testing = true
        status = nil
        Task {
            let result = await store.testConnection(base: urlText, key: keyText)
            switch result {
            case .success(let message):
                if store.saveConfig(base: urlText, key: keyText) {
                    status = message
                    isError = false
                } else {
                    status = "Conexão ok, mas não foi possível salvar a chave no Keychain"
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
