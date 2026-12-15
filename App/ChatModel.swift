import Foundation
import SwiftUI
import Combine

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

struct RunEventLine: Identifiable {
    let id = UUID()
    let time: Date
    let kind: String
    let text: String
}

/// Conversa ligada a um run durável (/v1/runs).
/// O turno roda no servidor; o app pode ir para segundo plano, ser suspenso ou ficar
/// offline e depois retoma o mesmo run com Last-Event-ID (replay) ou consulta o status.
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
    @Published var connectionNote: String?
    @Published var currentModel: String?
    @Published var currentProvider: String?
    @Published var hasOlderMessages = false
    @Published var loadingOlder = false
    @Published var pendingAttachments: [PendingAttachment] = []
    @Published var eventLog: [RunEventLine] = []
    @Published var runs: [RunHistoryEntry] = []

    private var runId: String?
    private var olderOffset = 0
    private let messagePageSize = 60
    private var lastSeq: Int?
    private var stopRequested = false
    private var streamTask: Task<Void, Never>?
    private var networkCancellable: AnyCancellable?

    init(session: HermesSession, store: HermesStore) {
        self.session = session
        self.store = store
        self.currentModel = session.model
        // Troca de rede (Wi-Fi <-> 5G) ou fim do modo aviao: reata o stream na hora,
        // sem esperar o socket antigo morrer por timeout.
        networkCancellable = store.$networkGeneration
            .dropFirst()
            .sink { [weak self] _ in
                self?.reattachOnForeground()
            }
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
        let cached = store.cachedMessages(sessionId: session.id)
        if !cached.isEmpty && messages.isEmpty {
            messages = cached
        }
        do {
            let page = try await store.fetchMessages(sessionId: session.id, limit: messagePageSize, offset: 0)
            messages = page.data
            olderOffset = page.returned
            hasOlderMessages = page.returned >= messagePageSize
            store.cacheMessages(sessionId: session.id, page.data)
        } catch {
            let msg = (error as? HermesStoreError)?.message ?? error.localizedDescription
            if messages.isEmpty {
                loadError = msg
            } else {
                loadError = "Sem conexão — mostrando a conversa salva. (\(msg))"
            }
        }
        loading = false
        runs = store.runs(for: session.id)
        if store.modelOptions == nil {
            await store.loadModelOptions()
            if (currentModel ?? "").isEmpty {
                currentModel = store.modelOptions?.model
            }
            if (currentProvider ?? "").isEmpty {
                currentProvider = store.modelOptions?.provider
            }
        }
        resumeIfNeeded()
    }

    /// Carrega o bloco anterior (mensagens mais antigas) e insere antes das atuais.
    func loadOlderMessages() async {
        guard hasOlderMessages, !loadingOlder else { return }
        loadingOlder = true
        defer { loadingOlder = false }
        do {
            let page = try await store.fetchMessages(sessionId: session.id, limit: messagePageSize,
                                                      offset: olderOffset)
            if !page.data.isEmpty {
                messages = SessionFilter.mergeMessages(page.data, into: messages)
                olderOffset += max(page.returned, page.data.count)
                store.cacheMessages(sessionId: session.id, messages)
            }
            hasOlderMessages = page.returned >= messagePageSize
        } catch {
            // mantem o botao; tenta de novo no proximo toque
        }
    }

    private func reloadMessages() async {
        let wanted = max(messagePageSize, min(messages.count, 200))
        if let page = try? await store.fetchMessages(sessionId: session.id, limit: wanted, offset: 0) {
            mergeLatest(page.data)
            hasOlderMessages = hasOlderMessages || page.returned >= messagePageSize
            store.cacheMessages(sessionId: session.id, messages)
            loadError = nil
        }
    }

    /// Substitui o bloco mais novo pelas versoes do servidor, mantendo as antigas ja carregadas
    /// e descartando mensagens otimistas locais (id nil) que agora tem linha no servidor.
    private func mergeLatest(_ fresh: [HermesMessage]) {
        let freshIds = Set(fresh.compactMap { $0.id })
        let older = messages.filter { m in
            guard let id = m.id else { return false }
            return !freshIds.contains(id)
        }
        messages = older + fresh
    }

    // MARK: - Send

    func send(_ rawText: String, attachments: [PendingAttachment] = []) {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !attachments.isEmpty, !isRunning else { return }
        errorText = nil
        noticeText = nil
        connectionNote = nil
        pendingApproval = nil
        streamingText = ""
        streamingReasoning = ""
        liveTools = []
        eventLog = []
        runId = nil
        lastSeq = nil
        stopRequested = false
        let displayText = text.isEmpty ? "Analise a imagem anexada." : text
        let shown = attachments.isEmpty ? displayText
            : displayText + " · [\(attachments.count) imagem(ns)]"
        messages.append(HermesMessage(role: "user", content: shown,
                                      timestamp: Date().timeIntervalSince1970))
        let images = attachments.map { $0.dataURL }
        isRunning = true
        statusLine = "Enviando…"
        logEvent("envio", attachments.isEmpty ? displayText
                  : "\(displayText) + \(attachments.count) imagem(ns)")
        let idempotencyKey = UUID().uuidString
        streamTask = Task { [weak self] in
            guard let self else { return }
            await self.startRun(text: displayText, images: images, idempotencyKey: idempotencyKey)
        }
    }

    private func logEvent(_ kind: String, _ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        eventLog.append(RunEventLine(time: Date(), kind: kind, text: String(clean.prefix(500))))
        if eventLog.count > 300 { eventLog.removeFirst(eventLog.count - 300) }
    }

    private func refreshRuns() {
        runs = store.runs(for: session.id)
    }

    /// Instrução para o run em andamento (mesmo efeito de digitar durante a execução no CLI).
    func steer(_ rawText: String) {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard let targetRun = runId ?? store.activeRun(for: session.id)?.runId, !targetRun.isEmpty else {
            errorText = "Nenhuma execução ativa para receber a instrução."
            return
        }
        noticeText = "Instrução enviada ao run…"
        logEvent("steer", String(text.prefix(200)))
        Task { [weak self] in
            guard let self else { return }
            do {
                let ok = try await self.store.steerRun(runId: targetRun, text: text)
                if !ok { self.errorText = "O run não aceitou a instrução" }
            } catch {
                self.errorText = (error as? HermesStoreError)?.message ?? error.localizedDescription
            }
        }
    }

    private func isTransient(_ error: Error) -> Bool {
        if let storeError = error as? HermesStoreError { return storeError.isTransient }
        return RetryPolicy.isTransient(error)
    }

    /// Envia o turno repetindo o MESMO POST (mesma Idempotency-Key) ate o servidor
    /// aceitar. Enquanto a conexao esta instavel, a tela nao trava nem mostra erro:
    /// fica "aguardando conexao para enviar" e dispara sozinha quando o servidor responder.
    private func startRun(text: String, images: [String], idempotencyKey: String) async {
        var attempt = 0
        while !Task.isCancelled {
            do {
                let modelForRun = (currentModel ?? "").isEmpty ? store.modelOptions?.model : currentModel
                let providerForRun = (currentProvider ?? "").isEmpty ? store.modelOptions?.provider : currentProvider
                let accepted = try await store.startRun(sessionId: session.id, input: text, images: images,
                                                         model: modelForRun, provider: providerForRun,
                                                         idempotencyKey: idempotencyKey)
                connectionNote = nil
                runId = accepted.runId
                lastSeq = nil
                store.saveActiveRun(sessionId: session.id, runId: accepted.runId, lastSeq: nil)
                store.recordRunStarted(runId: accepted.runId, sessionId: session.id, model: modelForRun)
                refreshRuns()
                logEvent("run", "Run aceito: \(accepted.runId)")
                statusLine = "Executando…"
                await followRun(accepted.runId)
                return
            } catch {
                if Task.isCancelled { break }
                if !isTransient(error) {
                    errorText = (error as? HermesStoreError)?.message ?? error.localizedDescription
                    isRunning = false
                    statusLine = nil
                    connectionNote = nil
                    return
                }
                attempt += 1
                let wait = min(6.0, 0.8 * Double(attempt))
                connectionNote = "Conexão instável — o envio dispara sozinho quando o servidor responder."
                statusLine = "Aguardando conexão para enviar…"
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            }
        }
        if Task.isCancelled {
            finishTurn(reload: true, status: "cancelled")
        }
    }

    // MARK: - Follow run (com reconexão)

    private func followRun(_ runId: String) async {
        var failures = 0
        while !Task.isCancelled {
            if stopRequested {
                _ = try? await store.rawRequest(method: "POST", path: "/v1/runs/\(runId)/stop")
                stopRequested = false
            }
            if failures > 0 {
                connectionNote = "Reconectando ao run…"
            }
            do {
                let finished = try await streamEvents(runId: runId)
                if finished { return }
                if await checkTerminal(runId: runId) { return }
                failures += 1
            } catch {
                if Task.isCancelled { return }
                if let storeError = error as? HermesStoreError,
                   case .http(let code, _) = storeError, code == 404 {
                    if await checkTerminal(runId: runId) { return }
                    noticeText = "O servidor não tem mais os eventos deste run."
                    finishTurn(reload: true, status: "failed")
                    return
                }
                failures += 1
            }
            if Task.isCancelled { return }
            let wait = min(10.0, pow(2.0, Double(min(failures, 4))))
            connectionNote = "Conexão caiu — o agente continua no servidor; reconecto em \(Int(wait))s…"
            statusLine = "Reconectando…"
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
        }
    }

    /// Lê o SSE do run. Devolve true se tratou um evento terminal.
    private func streamEvents(runId: String) async throws -> Bool {
        guard let url = store.apiURL(path: "/v1/runs/\(runId)/events") else {
            throw HermesStoreError.badURL
        }
        // Keepalive do servidor chega a cada 10 s; 35 s de silencio significa socket
        // meio-aberto (ex.: depois do app ficar suspenso). O timeout derruba e o loop
        // reabre com Last-Event-ID. O run no servidor nao e afetado.
        var req = store.makeRequest(url: url, accept: "text/event-stream", timeout: 35)
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        if let seq = lastSeq {
            req.setValue("\(seq)", forHTTPHeaderField: "Last-Event-ID")
        }
        let (bytes, response) = try await store.streamSession.bytes(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw HermesStoreError.network("Resposta inválida do servidor")
        }
        guard http.statusCode == 200 else {
            var buf = Data()
            for try await byte in bytes {
                buf.append(byte)
                if buf.count >= 4096 { break }
            }
            throw HermesStoreError.http(http.statusCode,
                                        store.friendlyError(status: http.statusCode, data: buf))
        }
        connectionNote = nil
        var lineBytes: [UInt8] = []
        var parser = SSEParser()
        var terminal = false
        for try await byte in bytes {
            if Task.isCancelled { break }
            if byte == 0x0A {
                var l = lineBytes
                if l.last == 0x0D { l.removeLast() }
                lineBytes.removeAll(keepingCapacity: true)
                let line = String(decoding: l, as: UTF8.self)
                if let ev = parser.consume(line: line) {
                    if handleRunEvent(ev) {
                        terminal = true
                        break
                    }
                }
            } else {
                lineBytes.append(byte)
            }
        }
        return terminal
    }

    /// Trata um frame SSE do run. Devolve true se for terminal.
    private func handleRunEvent(_ ev: SSEEvent) -> Bool {
        guard let env = SSEPayloadDecoder.decode(RunEnvelope.self, from: ev),
              let name = env.event else { return false }
        if let seq = env.seq {
            if seq > (lastSeq ?? -1) {
                lastSeq = seq
                if let rid = runId {
                    store.updateActiveRunSeq(sessionId: session.id, runId: rid, seq: seq)
                }
            }
        }
        switch name {
        case "message.delta":
            if let p = SSEPayloadDecoder.decode(RunDeltaEvent.self, from: ev), let d = p.delta {
                if streamingText.isEmpty { logEvent("resposta", "Resposta começando a chegar") }
                streamingText += d
            }

        case "message.interim":
            if let p = SSEPayloadDecoder.decode(RunTextEvent.self, from: ev),
               let t = p.text, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                liveTools.append(LiveTool(name: "nota", preview: t, state: .done))
                logEvent("nota", t)
            }

        case "reasoning.available":
            if let p = SSEPayloadDecoder.decode(RunTextEvent.self, from: ev),
               let t = p.text, !t.isEmpty {
                if streamingReasoning.isEmpty { logEvent("raciocínio", String(t.prefix(300))) }
                streamingReasoning = t
            }

        case "tool.started":
            if let p = SSEPayloadDecoder.decode(RunToolEvent.self, from: ev), let tool = p.tool {
                liveTools.append(LiveTool(name: tool, preview: p.preview ?? "", state: .running))
                logEvent("ferramenta", "▶ \(tool) \(p.preview ?? "")")
                statusLine = "\(tool)…"
            }

        case "tool.completed":
            if let p = SSEPayloadDecoder.decode(RunToolEvent.self, from: ev) {
                let failed = (p.error ?? false) == true
                let state: LiveTool.State = failed ? .failed : .done
                if let idx = liveTools.lastIndex(where: { $0.state == .running && (p.tool == nil || $0.name == p.tool) }) {
                    liveTools[idx].state = state
                    if let preview = p.preview, !preview.isEmpty {
                        liveTools[idx].preview = preview
                    }
                } else {
                    liveTools.append(LiveTool(name: p.tool ?? "ferramenta",
                                              preview: p.preview ?? "", state: state))
                }
                logEvent("ferramenta", (failed ? "✗ " : "✓ ") + (p.tool ?? "ferramenta") + " " + (p.preview ?? ""))
                statusLine = "Executando…"
            }

        case "approval.request":
            if let p = SSEPayloadDecoder.decode(RunApprovalEvent.self, from: ev) {
                if let r = p.runId { runId = r }
                let choices = (p.choices?.isEmpty == false) ? (p.choices ?? []) : ["once", "session", "deny"]
                pendingApproval = PendingApproval(
                    runId: p.runId ?? runId ?? "",
                    requestId: p.requestId,
                    command: p.command ?? p.description ?? "Ação requer aprovação",
                    choices: choices)
                logEvent("aprovação", p.command ?? p.description ?? "Ação requer aprovação")
                statusLine = "Aguardando aprovação"
            }

        case "approval.responded":
            logEvent("aprovação", "Resposta de aprovação enviada")

        case "run.steered":
            noticeText = "Instrução aplicada ao run"
            logEvent("steer", "Instrução aplicada ao run")

        case "subagent.start", "subagent.complete":
            logEvent("subagente", name)

        case "replay.truncated":
            noticeText = "Alguns eventos antigos saíram do buffer do servidor; vou usar o resultado final."
            logEvent("replay", "Buffer de eventos truncado no servidor")

        case "run.completed":
            if let p = SSEPayloadDecoder.decode(RunTerminalEvent.self, from: ev) {
                if let out = p.output, !out.isEmpty { streamingText = out }
                if let rt = p.runtime {
                    if let m = rt.model, !m.isEmpty {
                        currentModel = m
                        if let pr = rt.provider { currentProvider = pr }
                    }
                }
                if p.partial == true { noticeText = "Resposta parcial" }
            }
            logEvent("fim", "Execução concluída")
            finishTurn(reload: true, status: "completed")
            return true

        case "run.failed":
            if let p = SSEPayloadDecoder.decode(RunTerminalEvent.self, from: ev) {
                errorText = p.error ?? p.reason ?? p.failure ?? "A execução falhou"
            } else {
                errorText = "A execução falhou"
            }
            logEvent("fim", "Execução falhou")
            finishTurn(reload: true, status: "failed")
            return true

        case "run.cancelled", "run.interrupted":
            noticeText = "Execução interrompida"
            logEvent("fim", "Execução interrompida")
            finishTurn(reload: true, status: "cancelled")
            return true

        default:
            break
        }
        return false
    }

    /// Consulta GET /v1/runs/{id}; se terminal, aplica e encerra. true = terminou.
    private func checkTerminal(runId: String) async -> Bool {
        do {
            let st = try await store.runStatus(runId)
            let status = st.status ?? ""
            if ["completed", "failed", "cancelled", "interrupted"].contains(status) {
                if let out = st.output, !out.isEmpty { streamingText = out }
                if status == "failed" { errorText = st.error ?? "A execução falhou" }
                if status == "cancelled" || status == "interrupted" { noticeText = "Execução interrompida" }
                logEvent("fim", "Status do run: \(status)")
                finishTurn(reload: true, status: status == "interrupted" ? "cancelled" : status)
                return true
            }
            return false
        } catch let storeError as HermesStoreError {
            if case .http(let code, _) = storeError, code == 404 {
                store.clearActiveRun(sessionId: session.id, runId: runId)
                noticeText = "Este run não existe mais no servidor."
                finishTurn(reload: true, status: "failed")
                return true
            }
            return false
        } catch {
            return false
        }
    }

    /// Cancela o stream atual (que pode estar preso num socket meio-aberto) e
    /// assina o run ativo de novo, com Last-Event-ID. O run no servidor nao para.
    private func attach(to active: ActiveRunRecord) {
        streamTask?.cancel()
        streamTask = nil
        isRunning = true
        errorText = nil
        connectionNote = nil
        pendingApproval = nil
        streamingText = ""
        streamingReasoning = ""
        liveTools = []
        runId = active.runId
        lastSeq = active.lastSeq
        stopRequested = false
        statusLine = "Retomando execução…"
        streamTask = Task { [weak self] in
            guard let self else { return }
            if await self.checkTerminal(runId: active.runId) { return }
            await self.followRun(active.runId)
        }
    }

    /// Retoma um run ativo salvo em disco (app foi reaberto).
    func resumeIfNeeded() {
        guard !isRunning else { return }
        guard let active = store.activeRun(for: session.id) else { return }
        attach(to: active)
    }

    /// Chamado quando o app volta ao ativo ou a rede muda.
    /// Se ha run ativo, cancela o stream antigo e reata na hora; se nao ha, atualiza a conversa.
    func reattachOnForeground() {
        if let active = store.activeRun(for: session.id) {
            attach(to: active)
        } else if !isRunning {
            Task { [weak self] in
                guard let self else { return }
                await self.reloadMessages()
            }
        }
    }

    private func finishTurn(reload: Bool, status: String = "completed") {
        guard isRunning || runId != nil || store.activeRun(for: session.id) != nil else { return }
        isRunning = false
        statusLine = nil
        pendingApproval = nil
        connectionNote = nil
        stopRequested = false
        let activeId = runId
        runId = nil
        lastSeq = nil
        if let activeId {
            store.recordRunFinished(runId: activeId, status: status)
            refreshRuns()
        }
        store.clearActiveRun(sessionId: session.id, runId: activeId)
        let finalText = streamingText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !finalText.isEmpty {
            messages.append(HermesMessage(role: "assistant", content: streamingText,
                                          timestamp: Date().timeIntervalSince1970,
                                          reasoning: streamingReasoning.isEmpty ? nil : streamingReasoning))
        }
        streamingText = ""
        streamingReasoning = ""
        liveTools = []
        if reload {
            Task { [weak self] in await self?.reloadMessages() }
        }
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
        let targetRun = runId ?? store.activeRun(for: session.id)?.runId
        statusLine = "Interrompendo…"
        if let targetRun, !targetRun.isEmpty {
            stopRequested = true
            Task { [weak self] in
                guard let self else { return }
                _ = try? await self.store.rawRequest(method: "POST", path: "/v1/runs/\(targetRun)/stop")
            }
        } else {
            streamTask?.cancel()
            finishTurn(reload: true, status: "cancelled")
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
