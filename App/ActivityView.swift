import SwiftUI

@MainActor
struct ActivityView: View {
    @ObservedObject var model: ChatModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Execução atual") {
                    if model.isRunning {
                        HStack(spacing: 10) {
                            ProgressView().tint(Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(model.statusLine ?? "Executando…")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(Theme.text)
                                Text(model.modelLabel)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundColor(Theme.muted)
                            }
                        }
                        if model.pendingApproval != nil {
                            Text("Aguardando aprovação — veja o cartão na conversa.")
                                .font(.system(size: 12))
                                .foregroundColor(Theme.accent)
                        }
                        ForEach(model.liveTools) { tool in
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: icon(for: tool.state))
                                    .font(.system(size: 12))
                                    .foregroundColor(color(for: tool.state))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(tool.name)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundColor(Theme.text)
                                    if !tool.preview.isEmpty {
                                        Text(tool.preview)
                                            .font(.system(size: 11.5, design: .monospaced))
                                            .foregroundColor(Theme.muted)
                                            .lineLimit(4)
                                    }
                                }
                            }
                        }
                    } else {
                        Text("Nenhuma execução ativa agora.")
                            .font(.system(size: 13))
                            .foregroundColor(Theme.muted)
                    }
                }

                Section("Linha do tempo") {
                    if model.eventLog.isEmpty {
                        Text("Sem eventos ainda.")
                            .font(.system(size: 12))
                            .foregroundColor(Theme.muted)
                    }
                    ForEach(Array(model.eventLog.reversed().prefix(120))) { line in
                        HStack(alignment: .top, spacing: 8) {
                            Text(Self.time.string(from: line.time))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(Theme.muted)
                                .frame(width: 58, alignment: .leading)
                            Text(line.kind)
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(Theme.accent)
                                .frame(width: 66, alignment: .leading)
                                .lineLimit(1)
                            Text(line.text)
                                .font(.system(size: 11.5))
                                .foregroundColor(Theme.text)
                                .lineLimit(4)
                        }
                    }
                }

                Section("Histórico de execuções") {
                    if model.runs.isEmpty {
                        Text("Nenhum run registrado nesta conversa.")
                            .font(.system(size: 12))
                            .foregroundColor(Theme.muted)
                    }
                    ForEach(model.runs) { run in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Circle().fill(statusColor(run.status)).frame(width: 7, height: 7)
                                Text(run.status)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundColor(Theme.text)
                                Spacer()
                                Text(HermesFormat.relativeTime(run.startedAt))
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundColor(Theme.muted)
                            }
                            Text(run.runId)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(Theme.muted)
                                .lineLimit(1)
                            if let modelName = run.model, !modelName.isEmpty {
                                Text(modelName)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundColor(Theme.muted)
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
            .navigationTitle("Execuções")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Fechar") { dismiss() }
                        .foregroundColor(Theme.accent)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private static let time: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    private func icon(for state: LiveTool.State) -> String {
        switch state {
        case .running: return "circle.dotted"
        case .done: return "checkmark.circle.fill"
        case .failed: return "xmark.circle.fill"
        }
    }

    private func color(for state: LiveTool.State) -> Color {
        switch state {
        case .running: return Theme.accent
        case .done: return Theme.ok
        case .failed: return Theme.danger
        }
    }

    private func statusColor(_ status: String) -> Color {
        switch status {
        case "completed": return Theme.ok
        case "failed": return Theme.danger
        case "running": return Theme.accent
        default: return Theme.muted
        }
    }
}
