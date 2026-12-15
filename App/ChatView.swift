import SwiftUI

@MainActor
struct ChatView: View {
    @EnvironmentObject var store: HermesStore
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model: ChatModel
    @State private var draft = ""
    @State private var showModelPicker = false
    @State private var showActivity = false

    init(session: HermesSession) {
        _model = StateObject(wrappedValue: ChatModel(session: session, store: HermesStore.shared))
    }

    private var rows: [ChatRowItem] {
        var out: [ChatRowItem] = []
        var buffer: [HermesMessage] = []

        func flush() {
            if !buffer.isEmpty {
                out.append(ChatRowItem(id: out.count, kind: .worklog(buffer)))
                buffer = []
            }
        }

        for message in model.messages {
            let isTool = message.role == "tool"
            let assistantToolOnly = message.role == "assistant"
                && (message.toolCalls?.isEmpty == false)
                && message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if isTool || assistantToolOnly {
                buffer.append(message)
            } else {
                flush()
                out.append(ChatRowItem(id: out.count, kind: .message(message)))
            }
        }
        flush()
        return out
    }

    private var showStreaming: Bool {
        model.isRunning || !model.streamingText.isEmpty
            || !model.liveTools.isEmpty || !model.streamingReasoning.isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        if model.loading && model.messages.isEmpty {
                            HStack {
                                Spacer()
                                ProgressView().tint(Theme.accent)
                                Spacer()
                            }
                            .padding(.top, 40)
                        }
                        if let err = model.loadError {
                            banner(err, color: Theme.danger)
                        }
                        if model.hasOlderMessages {
                            Button {
                                Task { await model.loadOlderMessages() }
                            } label: {
                                HStack {
                                    Spacer()
                                    if model.loadingOlder {
                                        ProgressView().tint(Theme.accent)
                                    } else {
                                        Text("Carregar mensagens anteriores")
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundColor(Theme.muted)
                                    }
                                    Spacer()
                                }
                                .padding(.vertical, 8)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                        ForEach(rows) { row in
                            switch row.kind {
                            case .message(let message):
                                MessageRow(message: message)
                            case .worklog(let group):
                                WorklogCard(messages: group)
                            }
                        }
                        if showStreaming {
                            StreamingRow(model: model)
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 10)
                    .padding(.bottom, 16)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: model.messages.count) { _ in
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
                .onChange(of: model.streamingText.count) { _ in
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
                .onChange(of: model.liveTools.count) { _ in
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }

            if let notice = model.noticeText {
                banner(notice, color: Theme.muted)
            }
            if let conn = model.connectionNote {
                banner(conn, color: Theme.accent)
            }
            if let err = model.errorText {
                banner(err, color: Theme.danger)
            }
            if let approval = model.pendingApproval {
                ApprovalCard(approval: approval) { choice in
                    model.respondApproval(choice)
                }
            }
            ComposerView(text: $draft,
                         attachments: $model.pendingAttachments,
                         isRunning: model.isRunning,
                         modelLabel: model.modelLabel,
                         statusLine: model.statusLine,
                         onSend: { sendDraft() },
                         onSteer: { steerDraft() },
                         onStop: { model.stop() },
                         onPickModel: { showModelPicker = true })
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle(model.session.displayTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.bg, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    showActivity = true
                } label: {
                    Image(systemName: "list.bullet.rectangle")
                }
            }
        }
        .sheet(isPresented: $showActivity) {
            ActivityView(model: model)
        }
        .sheet(isPresented: $showModelPicker) {
            ModelPickerView(currentModel: model.currentModel) { provider, name in
                Task { await model.chooseModel(provider: provider, model: name) }
            }
            .environmentObject(store)
        }
        .task {
            await model.load()
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                model.reattachOnForeground()
            }
        }
    }

    private func sendDraft() {
        let text = draft
        let attachments = model.pendingAttachments
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty else { return }
        draft = ""
        model.pendingAttachments = []
        model.send(text, attachments: attachments)
    }

    private func steerDraft() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        draft = ""
        model.steer(text)
    }

    private func banner(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundColor(color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Theme.panel)
    }
}

struct ChatRowItem: Identifiable {
    enum Kind {
        case message(HermesMessage)
        case worklog([HermesMessage])
    }

    let id: Int
    let kind: Kind
}
