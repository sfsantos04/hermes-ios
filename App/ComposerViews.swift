import SwiftUI
import PhotosUI

@MainActor
struct ComposerView: View {
    @Binding var text: String
    @Binding var attachments: [PendingAttachment]
    let isRunning: Bool
    let modelLabel: String
    let statusLine: String?
    let onSend: () -> Void
    let onSteer: () -> Void
    let onStop: () -> Void
    let onPickModel: () -> Void

    @State private var pickedItems: [PhotosPickerItem] = []
    @State private var loadingAttachments = false

    private var textReady: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var canSend: Bool { textReady || !attachments.isEmpty }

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
            if !attachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(attachments) { att in
                            ZStack(alignment: .topTrailing) {
                                Image(uiImage: att.preview)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 52, height: 52)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                Button {
                                    attachments.removeAll { $0.id == att.id }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 16))
                                        .foregroundColor(Theme.text)
                                        .background(Circle().fill(Theme.bg))
                                }
                                .buttonStyle(.plain)
                                .offset(x: 5, y: -5)
                            }
                        }
                        if loadingAttachments {
                            ProgressView()
                                .tint(Theme.accent)
                                .frame(width: 52, height: 52)
                        }
                    }
                    .padding(.top, 6)
                    .padding(.horizontal, 2)
                }
            }
            HStack(alignment: .bottom, spacing: 8) {
                PhotosPicker(selection: $pickedItems, maxSelectionCount: 4, matching: .images) {
                    Image(systemName: "photo.on.rectangle")
                        .font(.system(size: 17))
                        .foregroundColor(Theme.accent)
                        .frame(width: 38, height: 38)
                        .background(Theme.panel)
                        .clipShape(Circle())
                }
                .disabled(isRunning)
                .opacity(isRunning ? 0.4 : 1)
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
                    if textReady && attachments.isEmpty {
                        Button(action: onSteer) {
                            Image(systemName: "paperplane.fill")
                                .font(.system(size: 14))
                                .foregroundColor(Theme.bg)
                                .frame(width: 38, height: 38)
                                .background(Theme.accent)
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                    }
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
        .onChange(of: pickedItems) { items in
            guard !items.isEmpty else { return }
            loadingAttachments = true
            Task {
                for (i, item) in items.enumerated() {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let att = AttachmentEncoder.make(from: data, name: "foto-\(i + 1).jpg") {
                        attachments.append(att)
                    }
                }
                pickedItems = []
                loadingAttachments = false
            }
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
