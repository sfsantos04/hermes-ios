import SwiftUI

struct ComposerView: View {
    @Binding var text: String
    let isRunning: Bool
    let modelLabel: String
    let statusLine: String?
    let onSend: () -> Void
    let onStop: () -> Void
    let onPickModel: () -> Void

    private var canSend: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Button(action: onPickModel) {
                    HStack(spacing: 4) {
                        Image(systemName: "cpu")
                            .font(.system(size: 10))
                        Text(modelLabel)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 8, weight: .semibold))
                    }
                    .foregroundColor(Theme.accent)
                }
                .buttonStyle(.plain)
                Spacer(minLength: 8)
                if let statusLine, isRunning {
                    Text(statusLine)
                        .font(.system(size: 10.5))
                        .foregroundColor(Theme.muted)
                        .lineLimit(1)
                }
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Mensagem", text: $text, axis: .vertical)
                    .lineLimit(1...6)
                    .font(.system(size: 15))
                    .foregroundColor(Theme.text)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(Theme.panel)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(Theme.border, lineWidth: 1)
                    )
                if isRunning {
                    Button(action: onStop) {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 14))
                            .foregroundColor(Theme.bg)
                            .frame(width: 38, height: 38)
                            .background(Theme.danger)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                } else {
                    Button(action: onSend) {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(Theme.bg)
                            .frame(width: 38, height: 38)
                            .background(canSend ? Theme.accent : Theme.muted)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSend)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .background(Theme.bg)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Theme.border)
                .frame(height: 1)
        }
    }
}

struct ApprovalCard: View {
    let approval: PendingApproval
    let onChoice: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(Theme.accent)
                    .font(.system(size: 12))
                Text("Aprovação necessária")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(Theme.text)
                Spacer()
            }
            ScrollView {
                Text(approval.command)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundColor(Theme.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .frame(maxHeight: 120)
            .padding(8)
            .background(Theme.codeBg)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(approval.choices, id: \.self) { choice in
                        Button {
                            onChoice(choice)
                        } label: {
                            Text(HermesFormat.approvalLabel(choice))
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundColor(HermesFormat.isDeny(choice) ? Theme.danger : Theme.bg)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(HermesFormat.isDeny(choice) ? Theme.panelHi : Theme.accent)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(12)
        .background(Theme.panelHi)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Theme.border)
                .frame(height: 1)
        }
    }
}
