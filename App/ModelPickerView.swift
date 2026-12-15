import SwiftUI

@MainActor
struct ModelPickerView: View {
    @EnvironmentObject var store: HermesStore
    @Environment(\.dismiss) private var dismiss
    let currentModel: String?
    let onPick: (String, String) -> Void

    @State private var query = ""

    private func providers(_ options: ModelOptions) -> [ProviderOption] {
        options.providers.filter { !$0.models.isEmpty && $0.authenticated != false }
    }

    private func models(_ provider: ProviderOption) -> [String] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if needle.isEmpty { return provider.models }
        return provider.models.filter { $0.lowercased().contains(needle) }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bg.ignoresSafeArea()
                Group {
                    if let options = store.modelOptions {
                        List {
                            if let current = currentModel, !current.isEmpty {
                                Section("Atual") {
                                    Text(current)
                                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                        .foregroundColor(Theme.accent)
                                }
                            }
                            ForEach(providers(options)) { provider in
                                let filtered = models(provider)
                                if !filtered.isEmpty {
                                    Section(provider.name ?? provider.slug) {
                                        ForEach(filtered, id: \.self) { name in
                                            Button {
                                                onPick(provider.slug, name)
                                                dismiss()
                                            } label: {
                                                HStack(spacing: 8) {
                                                    Text(name)
                                                        .font(.system(size: 13, design: .monospaced))
                                                        .foregroundColor(Theme.text)
                                                        .lineLimit(1)
                                                    Spacer()
                                                    if name == currentModel {
                                                        Image(systemName: "checkmark")
                                                            .font(.system(size: 11, weight: .bold))
                                                            .foregroundColor(Theme.accent)
                                                    }
                                                }
                                                .contentShape(Rectangle())
                                            }
                                            .buttonStyle(.plain)
                                            .listRowBackground(Theme.bg)
                                            .listRowSeparatorTint(Theme.border)
                                        }
                                    }
                                }
                            }
                        }
                        .listStyle(.plain)
                        .scrollContentBackground(.hidden)
                    } else {
                        ProgressView().tint(Theme.accent)
                    }
                }
            }
            .navigationTitle("Modelo")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "Filtrar modelos")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Fechar") { dismiss() }
                        .foregroundColor(Theme.accent)
                }
            }
            .task {
                if store.modelOptions == nil {
                    await store.loadModelOptions()
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
