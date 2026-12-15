import Foundation
import SwiftUI

struct LiveTool: Identifiable, Equatable {
    enum State { case running, done, failed }
    let id = UUID()
    let name: String
    var preview: String
    var state: State
}

struct PendingApproval: Identifiable {
    let id = UUID()
    let runId: String
    let requestId: String?
    let command: String
    let choices: [String]
}

@MainActor
final class ChatModel: ObservableObject {
    let store: HermesStore
    let session: HermesSession

    @Published var messages: [HermesMessage] = []
    @Published var loading = true
    @Published var loadError: String?
    @Published var streamingText = ""
    @Published var streamingReasoning = ""
    @Published var liveTools: [LiveTool] = []
    @Published var isRunning = false
    @Published var statusLine: String?
    @Published var pendingApproval: PendingApproval?
    @Published var errorText: String?
    @Published var noticeText: String?
    @Published var currentModel: String?
    @Published var currentProvider: String?

    private var runId: String?
    private var streamTask: Task<Void, Never>?

    init(session: HermesSession, store: HermesStore) {
        self.session = session
        self.store = store
        self.currentModel = session.model
    }

    var modelLabel: String {
        let m = (currentModel ?? "").trimmingCharacters(in: .whitespaces)
        if !m.isEmpty { return m }
        if let g = store.modelOptions?.model, !g.isEmpty { return g }
        return "padrão do servidor"
    }

    // MARK: - History

    func load() async {
        loading = true
        loadError = nil
        do {
            messages = try await store.fetchMessages(sessionId: session.id)
        } catch {
            loadError = (error as? HermesStoreError)?.message ?? error.localizedDescription
        }
        loading = false
        if store.modelOptions == nil {
            await store.loadModelOptions()
            if currentModel == nil || (currentModel ?? "").isEmpty {
                currentModel = store.modelOptions?.model
                currentProvider = store.modelOptions?.provider
            }
        }
    }

    private func reloadMessages() async {
        if let fresh = try? await store.fetchMessages(sessionId: session.id), !fresh.isEmpty {
            messages = fresh
        }
    }

    // MARK: - Send

    func send(_ rawText: String) {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isRunning else { return }
        errorText = nil
        noticeText = nil
        pendingApproval = nil
        streamingText = ""
        streamingReasoning = ""
        liveTools = []
        runId = nil
        messages.append(HermesMessage(role: "user", content: text,
                                      timestamp: Date().timeIntervalSince1970))
        isRunning = true
        statusLine = "Enviando..."
        streamTask = Task { [weak self] in
            guard let self else { return }
            await self.runStream(message: text)
        }
    }

    private func runStream(message: String) async {
        defer {
            isRunning = false
            statusLine = nil
        }
        do {
            guard let url = HermesEndpoint.url(base: store.baseURL,
                                               path: HermesEndpoint.sessionPath(session.id, suffix: "/chat/stream")) else {
                errorText = "Configuração ausente"
                return
            }
            let payload = try JSONEncoder().encode(ChatBody(message: message, model: currentModel, provider: currentProvider))
            var req = store.makeRequest(url: url, method: "POST", body: payload, accept: "text/event-stream")
            req.setValue("text/event-stream", forHTTPHeaderField: "Accept")

            let (bytes, response) = try await store.streamSession.bytes(for: req)
            guard let http = response as? HTTPURLResponse else {
                errorText = "Resposta inválida do servidor"
                return
            }
            guard http.statusCode == 200 else {
                var buf = Data()
                for try await byte in bytes {
                    buf.append(byte)
                    if buf.count >= 4096 { break }
                }
                errorText = store.friendlyError(status: http.statusCode, data: buf)
                return
            }

            var lineBytes: [UInt8] = []
            var parser = SSEParser()
            for try await byte in bytes {
                if Task.isCancelled { break }
                if byte == 0x0A {
                    var l = lineBytes
                    if l.last == 0x0D { l.removeLast() }
                    lineBytes.removeAll(keepingCapacity: true)
                    let line = String(decoding: l, as: UTF8.self)
                    if let ev = parser.consume(line: line) {
                        handle(ev)
                    }
                } else {
                    lineBytes.append(byte)
                }
            }
            finishTurn()
        } catch is CancellationError {
            finishTurn()
        } catch let urlError as URLError where urlError.code == .cancelled {
            finishTurn()
        } catch {
            if RetryPolicy.isTransient(error) {
                noticeText = "Conexão caiu durante a execução. Atualizando a conversa…"
                Task { [weak self] in await self?.reloadMessages() }
            } else {
                errorText = "Falha de rede: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - Event handling

    private func handle(_ ev: SSEEvent) {
        switch ev.event {
        case "message.started":
            if let p = SSEPayloadDecoder.decode(EventMessage.self, from: ev), let r = p.runId {
                runId = r
            }
            statusLine = "Pensando…"

        case "assistant.delta":
            if let p = SSEPayloadDecoder.decode(EventDelta.self, from: ev), let d = p.delta {
                streamingText += d
            }

        case "assistant.commentary":
            if let p = SSEPayloadDecoder.decode(EventDelta.self, from: ev),
               let t = p.text, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                liveTools.append(LiveTool(name: "nota", preview: t, state: .done))
            }

        case "tool.progress":
            if let p = SSEPayloadDecoder.decode(EventTool.self, from: ev) {
                if p.toolName == "_thinking" {
                    if let d = p.delta, !d.isEmpty { streamingReasoning = d }
                    statusLine = "Pensando…"
                } else if let name = p.toolName {
                    statusLine = "\(name)…"
                }
            }

        case "tool.started":
            if let p = SSEPayloadDecoder.decode(EventTool.self, from: ev), let name = p.toolName {
                liveTools.append(LiveTool(name: name, preview: p.preview ?? "", state: .running))
                statusLine = "\(name)…"
            }

        case "tool.completed", "tool.failed":
            if let p = SSEPayloadDecoder.decode(EventTool.self, from: ev) {
                let state: LiveTool.State = ev.event == "tool.failed" ? .failed : .done
                if let idx = liveTools.lastIndex(where: { $0.state == .running && (p.toolName == nil || $0.name == p.toolName) }) {
                    liveTools[idx].state = state
                } else {
                    liveTools.append(LiveTool(name: p.toolName ?? "ferramenta",
                                              preview: p.preview ?? "", state: state))
                }
                statusLine = "Pensando…"
            }

        case "approval.request":
            if let p = SSEPayloadDecoder.decode(EventApproval.self, from: ev) {
                if let r = p.runId { runId = r }
                let choices = (p.choices?.isEmpty == false) ? (p.choices ?? []) : ["once", "session", "deny"]
                pendingApproval = PendingApproval(
                    runId: p.runId ?? runId ?? "",
                    requestId: p.requestId,
                    command: p.command ?? p.description ?? "Ação requer aprovação",
                    choices: choices)
                statusLine = "Aguardando aprovação"
            }

        case "assistant.completed":
            if let p = SSEPayloadDecoder.decode(EventCompleted.self, from: ev) {
                if let c = p.content, !c.isEmpty { streamingText = c }
                if let rt = p.runtime {
                    if let m = rt.model, !m.isEmpty {
                        currentModel = m
                        if let pr = rt.provider { currentProvider = pr }
                    }
                }
                if p.partial == true && p.completed == false {
                    noticeText = "Resposta parcial"
                }
            }

        case "run.completed":
            finishTurn()

        case "run.cancelled":
            noticeText = "Execução interrompida"
            finishTurn()

        case "run.failed":
            if let p = SSEPayloadDecoder.decode(EventCompleted.self, from: ev) {
                errorText = p.error ?? p.failure ?? p.reason ?? "A execução falhou"
            } else {
                errorText = "A execução falhou"
            }
            finishTurn()

        case "error":
            if let p = SSEPayloadDecoder.decode(EventError.self, from: ev) {
                errorText = p.message ?? "Erro no servidor"
            }

        case "done":
            finishTurn()

        default:
            break
        }
    }

    private func finishTurn() {
        guard isRunning else { return }
        isRunning = false
        statusLine = nil
        pendingApproval = nil
        runId = nil
        // Mostra o texto final na hora e sincroniza o transcrito real (com ferramentas) em seguida.
        let finalText = streamingText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !finalText.isEmpty {
            messages.append(HermesMessage(role: "assistant", content: streamingText,
                                          timestamp: Date().timeIntervalSince1970,
                                          reasoning: streamingReasoning.isEmpty ? nil : streamingReasoning))
        }
        streamingText = ""
        streamingReasoning = ""
        liveTools = []
        Task { [weak self] in await self?.reloadMessages() }
    }

    // MARK: - Controls

    func respondApproval(_ choice: String) {
        guard let appr = pendingApproval else { return }
        pendingApproval = nil
        statusLine = "Executando…"
        let targetRun = appr.runId.isEmpty ? (runId ?? "") : appr.runId
        Task { [weak self] in
            guard let self else { return }
            do {
                guard !targetRun.isEmpty else {
                    self.errorText = "Run id ausente para responder a aprovação"
                    return
                }
                let body = try JSONEncoder().encode(ApprovalBody(choice: choice, requestId: appr.requestId))
                _ = try await self.store.rawRequest(method: "POST",
                                                    path: "/v1/runs/\(targetRun)/approval",
                                                    body: body)
            } catch {
                self.errorText = (error as? HermesStoreError)?.message ?? error.localizedDescription
            }
        }
    }

    func stop() {
        guard isRunning else { return }
        let targetRun = runId
        statusLine = "Interrompendo…"
        Task { [weak self] in
            guard let self else { return }
            if let targetRun, !targetRun.isEmpty {
                _ = try? await self.store.rawRequest(method: "POST", path: "/v1/runs/\(targetRun)/stop")
            } else {
                self.streamTask?.cancel()
            }
        }
    }

    func chooseModel(provider: String, model: String) async {
        currentProvider = provider
        currentModel = model
        let rt = await store.lockModel(sessionId: session.id, provider: provider, model: model)
        if let rt {
            if let m = rt.model, !m.isEmpty { currentModel = m }
            if let p = rt.provider, !p.isEmpty { currentProvider = p }
        }
    }
}
