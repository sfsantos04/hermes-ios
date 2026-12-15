import Foundation
import SwiftUI
import Network

enum HermesStoreError: Error {
    case badURL
    case network(String)
    case http(Int, String)

    var message: String {
        switch self {
        case .badURL: return "URL do servidor inválida"
        case .network(let m): return m
        case .http(_, let m): return m
        }
    }

    /// Falha transitoria que vale repetir (5xx, 429, 408).
    var isTransient: Bool {
        if case .http(let code, _) = self { return RetryPolicy.isTransientStatus(code) }
        return false
    }
}

struct SessionEnvelope: Decodable {
    let session: HermesSession
}

struct ActiveRunRecord: Codable {
    let sessionId: String
    let runId: String
    var lastSeq: Int?
    var updatedAt: Double
}

@MainActor
final class HermesStore: ObservableObject {
    static let shared = HermesStore()

    @Published var baseURL: String
    @Published var profileName: String
    @Published var configured: Bool
    @Published var sessions: [HermesSession]
    @Published var isLoading = false
    @Published var loadingMore = false
    @Published var hasMore = false
    @Published var showCron: Bool
    @Published var errorText: String?
    @Published var modelOptions: ModelOptions?
    /// Incrementa a cada mudanca de rede utilizavel (Wi-Fi <-> celular, volta do aviao).
    @Published var networkGeneration = 0

    private(set) var apiKey: String
    private(set) var profileKey: String
    private var offset = 0
    private let pageSize = 50
    private var activeRuns: [String: ActiveRunRecord]
    let streamSession: URLSession
    private let pathMonitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(label: "br.sfsantos.hermes.network")

    private init() {
        let defaults = UserDefaults.standard
        let storedBase = defaults.string(forKey: "hermes.baseURL") ?? ""
        let storedCron = defaults.bool(forKey: "hermes.showCron")
        let storedKey = Keychain.load() ?? ""
        let storedProfile = defaults.string(forKey: "hermes.profile") ?? ""
        let storedProfileKey = Keychain.load(account: "profile-key") ?? ""
        let storedRuns = Self.readCache([String: ActiveRunRecord].self, file: "active_runs.json") ?? [:]
        baseURL = storedBase
        showCron = storedCron
        apiKey = storedKey
        profileName = storedProfile
        profileKey = storedProfileKey
        configured = HermesEndpoint.normalizedBase(storedBase) != nil && (!storedKey.isEmpty || !storedProfileKey.isEmpty)
        _sessions = Published(initialValue: Self.readCache([HermesSession].self, file: "sessions.json") ?? [])
        activeRuns = storedRuns

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 600
        config.timeoutIntervalForResource = 3600
        config.waitsForConnectivity = true
        streamSession = URLSession(configuration: config)

        pathMonitor.pathUpdateHandler = { [weak self] path in
            let usable = path.status == .satisfied
            Task { @MainActor in
                guard let self, usable else { return }
                self.networkGeneration += 1
            }
        }
        pathMonitor.start(queue: monitorQueue)
    }

    // MARK: - Local cache (offline) e runs ativos

    private static var supportDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("HermesCache", isDirectory: true)
    }

    private static func cacheFile(_ name: String) -> URL {
        supportDir.appendingPathComponent(name)
    }

    private static func readCache<T: Decodable>(_ type: T.Type, file name: String) -> T? {
        guard let data = try? Data(contentsOf: cacheFile(name)) else { return nil }
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return try? d.decode(type, from: data)
    }

    private static func writeCache<T: Encodable>(_ value: T, file name: String) {
        let dir = supportDir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: cacheFile(name), options: .atomic)
    }

    private static func safeFile(_ raw: String) -> String {
        raw.map { ch -> String in
            if ch.isLetter || ch.isNumber || ch == "_" || ch == "-" { return String(ch) }
            return "_"
        }.joined()
    }

    func cachedMessages(sessionId: String) -> [HermesMessage] {
        Self.readCache([HermesMessage].self, file: "messages-\(Self.safeFile(sessionId)).json") ?? []
    }

    private func saveMessagesCache(sessionId: String, _ messages: [HermesMessage]) {
        let trimmed = Array(messages.suffix(800))
        Self.writeCache(trimmed, file: "messages-\(Self.safeFile(sessionId)).json")
    }

    func activeRun(for sessionId: String) -> ActiveRunRecord? {
        activeRuns[sessionId]
    }

    func saveActiveRun(sessionId: String, runId: String, lastSeq: Int?) {
        activeRuns[sessionId] = ActiveRunRecord(sessionId: sessionId, runId: runId,
                                                lastSeq: lastSeq,
                                                updatedAt: Date().timeIntervalSince1970)
        Self.writeCache(activeRuns, file: "active_runs.json")
    }

    func updateActiveRunSeq(sessionId: String, runId: String, seq: Int) {
        guard !runId.isEmpty, var record = activeRuns[sessionId], record.runId == runId else { return }
        if let current = record.lastSeq, current >= seq { return }
        record.lastSeq = seq
        record.updatedAt = Date().timeIntervalSince1970
        activeRuns[sessionId] = record
        Self.writeCache(activeRuns, file: "active_runs.json")
    }

    func clearActiveRun(sessionId: String, runId: String? = nil) {
        if let runId, activeRuns[sessionId]?.runId != runId { return }
        activeRuns.removeValue(forKey: sessionId)
        Self.writeCache(activeRuns, file: "active_runs.json")
    }

    // MARK: - Requests

    /// Base efetiva: prefixo /p/<perfil> quando um perfil multiplexado esta selecionado.
    var requestBase: String {
        let p = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
        if p.isEmpty { return baseURL }
        return baseURL + "/p/" + p
    }

    /// Chave efetiva: a do perfil quando definida, senao a do gateway.
    var requestKey: String {
        profileKey.isEmpty ? apiKey : profileKey
    }

    func apiURL(path: String, query: [(String, String)] = []) -> URL? {
        HermesEndpoint.url(base: requestBase, path: path, query: query)
    }

    func makeRequest(url: URL, method: String = "GET", body: Data? = nil,
                     accept: String = "application/json", key: String? = nil,
                     timeout: TimeInterval = 120) -> URLRequest {
        var r = URLRequest(url: url)
        r.httpMethod = method
        r.setValue("Bearer \(key ?? requestKey)", forHTTPHeaderField: "Authorization")
        r.setValue(accept, forHTTPHeaderField: "Accept")
        if let body {
            r.httpBody = body
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        r.timeoutInterval = timeout
        return r
    }

    private func isTransient(_ error: Error) -> Bool {
        if let storeError = error as? HermesStoreError, case .http(let code, _) = storeError {
            return RetryPolicy.isTransientStatus(code)
        }
        return RetryPolicy.isTransient(error)
    }

    /// Repete a operacao em falhas transitorias (timeout, conexao perdida, 5xx/429).
    /// Use apenas em chamadas idempotentes (GET/DELETE).
    private func withRetry<T>(_ operation: () async throws -> T) async throws -> T {
        let attempts = RetryPolicy.delaysSeconds.count + 1
        var lastError: Error = HermesStoreError.network("falha de rede")
        for attempt in 0..<attempts {
            do {
                return try await operation()
            } catch {
                lastError = error
                if !isTransient(error) || attempt == attempts - 1 { throw error }
                let wait = RetryPolicy.delaysSeconds[attempt]
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            }
        }
        throw lastError
    }

    func latencyProbe() async -> String {
        var parts: [String] = []
        if let url = HermesEndpoint.url(base: requestBase, path: "/health") {
            let t0 = Date()
            do {
                let (_, resp) = try await streamSession.data(for: makeRequest(url: url, timeout: 8))
                let ms = Date().timeIntervalSince(t0) * 1000
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                parts.append(String(format: "health %d · %.0f ms", code, ms))
            } catch {
                parts.append("health sem resposta: \(error.localizedDescription)")
            }
        }
        if let url = HermesEndpoint.url(base: requestBase, path: "/api/sessions", query: [("limit", "1")]) {
            let t0 = Date()
            do {
                let (_, resp) = try await streamSession.data(for: makeRequest(url: url, timeout: 8))
                let ms = Date().timeIntervalSince(t0) * 1000
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                parts.append(String(format: "sessions %d · %.0f ms", code, ms))
            } catch {
                parts.append("sessions sem resposta: \(error.localizedDescription)")
            }
        }
        return parts.joined(separator: " · ")
    }

    nonisolated func friendlyError(status: Int, data: Data) -> String {
        if let body = try? JSONDecoder().decode(APIErrorBody.self, from: data), !body.text.isEmpty {
            if status == 401 { return "Chave de API inválida (401): \(body.text)" }
            return "HTTP \(status): \(body.text)"
        }
        let raw = String(decoding: data.prefix(200), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if status == 401 { return "Chave de API inválida ou ausente (401)" }
        return raw.isEmpty ? "HTTP \(status)" : "HTTP \(status): \(raw)"
    }

    nonisolated static func pathString(_ path: [CodingKey]) -> String {
        let s = path.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
        return s.isEmpty ? "raiz" : s
    }

    nonisolated static func describe(_ error: Error) -> String {
        if let dec = error as? DecodingError {
            switch dec {
            case .typeMismatch(_, let ctx):
                return "tipo errado em \(pathString(ctx.codingPath))"
            case .keyNotFound(let key, let ctx):
                return "campo ausente '\(key.stringValue)' em \(pathString(ctx.codingPath))"
            case .valueNotFound(_, let ctx):
                return "valor nulo em \(pathString(ctx.codingPath))"
            case .dataCorrupted(let ctx):
                return "JSON inválido em \(pathString(ctx.codingPath))"
            @unknown default:
                return "erro de decodificação"
            }
        }
        return error.localizedDescription
    }

    private func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }

    func getJSON<T: Decodable>(_ type: T.Type, path: String, query: [(String, String)] = []) async throws -> T {
        guard let url = HermesEndpoint.url(base: requestBase, path: path, query: query) else {
            throw HermesStoreError.badURL
        }
        return try await withRetry {
            let (data, resp) = try await streamSession.data(for: makeRequest(url: url, timeout: 25))
            guard let http = resp as? HTTPURLResponse else {
                throw HermesStoreError.network("Resposta inválida do servidor")
            }
            guard (200..<300).contains(http.statusCode) else {
                throw HermesStoreError.http(http.statusCode,
                                            friendlyError(status: http.statusCode, data: data))
            }
            do {
                return try decoder().decode(type, from: data)
            } catch {
                throw HermesStoreError.network("Decodificação falhou: \(Self.describe(error))")
            }
        }
    }

    func postJSON<T: Decodable, B: Encodable>(_ type: T.Type, method: String = "POST",
                                              path: String, body: B) async throws -> T {
        guard let url = HermesEndpoint.url(base: requestBase, path: path) else {
            throw HermesStoreError.badURL
        }
        let payload = try JSONEncoder().encode(body)
        let (data, resp) = try await streamSession.data(for: makeRequest(url: url, method: method, body: payload))
        guard let http = resp as? HTTPURLResponse else {
            throw HermesStoreError.network("Resposta inválida do servidor")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw HermesStoreError.network(friendlyError(status: http.statusCode, data: data))
        }
        do {
            return try decoder().decode(type, from: data)
        } catch {
            throw HermesStoreError.network("Decodificação falhou: \(Self.describe(error))")
        }
    }

    @discardableResult
    func rawRequest(method: String, path: String, body: Data? = nil) async throws -> Data {
        guard let url = HermesEndpoint.url(base: requestBase, path: path) else {
            throw HermesStoreError.badURL
        }
        let perform: () async throws -> Data = {
            let (data, resp) = try await self.streamSession.data(for: self.makeRequest(url: url, method: method, body: body))
            guard let http = resp as? HTTPURLResponse else {
                throw HermesStoreError.network("Resposta inválida do servidor")
            }
            guard (200..<300).contains(http.statusCode) else {
                throw HermesStoreError.http(http.statusCode,
                                            self.friendlyError(status: http.statusCode, data: data))
            }
            return data
        }
        if method == "GET" || method == "DELETE" {
            return try await withRetry(perform)
        }
        return try await perform()
    }

    // MARK: - Config

    func testConnection(base rawBase: String, key: String) async -> Result<String, HermesStoreError> {
        guard let base = HermesEndpoint.normalizedBase(rawBase), !key.isEmpty else {
            return .failure(.network("Informe a URL e a chave da API"))
        }
        struct Health: Decodable {
            let status: String?
            let version: String?
        }
        do {
            let healthURL = HermesEndpoint.url(base: base, path: "/health")!
            let (hdata, hresp) = try await streamSession.data(for: makeRequest(url: healthURL, key: key))
            let hcode = (hresp as? HTTPURLResponse)?.statusCode ?? 0
            guard hcode == 200 else {
                return .failure(.network(friendlyError(status: hcode, data: hdata)))
            }
            let health = try? JSONDecoder().decode(Health.self, from: hdata)

            guard let sessionsURL = HermesEndpoint.url(base: base, path: "/api/sessions",
                                                       query: [("limit", "1")]) else {
                return .failure(.badURL)
            }
            let (sdata, sresp) = try await streamSession.data(for: makeRequest(url: sessionsURL, key: key))
            let scode = (sresp as? HTTPURLResponse)?.statusCode ?? 0
            guard scode == 200 else {
                return .failure(.network(friendlyError(status: scode, data: sdata)))
            }
            _ = try? decoder().decode(SessionsPage.self, from: sdata)

            let version = health?.version ?? "?"
            return .success("Hermes \(version) conectado")
        } catch {
            return .failure(.network("Sem resposta: \(error.localizedDescription)"))
        }
    }

    @discardableResult
    func saveConfig(base rawBase: String, key: String) -> Bool {
        guard let base = HermesEndpoint.normalizedBase(rawBase), !key.isEmpty else { return false }
        baseURL = base
        apiKey = key
        configured = true
        UserDefaults.standard.set(base, forKey: "hermes.baseURL")
        return Keychain.save(key)
    }

    func setShowCron(_ value: Bool) {
        showCron = value
        UserDefaults.standard.set(value, forKey: "hermes.showCron")
    }

    func updateBaseURL(_ raw: String) -> Bool {
        guard let base = HermesEndpoint.normalizedBase(raw) else { return false }
        baseURL = base
        UserDefaults.standard.set(base, forKey: "hermes.baseURL")
        return true
    }

    func testCurrentConnection(base rawBase: String) async -> Result<String, HermesStoreError> {
        await testConnection(base: rawBase, key: requestKey)
    }

    func currentApiKey() -> String { apiKey }
    func currentProfileKey() -> String { profileKey }

    /// Salva o perfil selecionado ("" = default) e, se vier, a chave do perfil no Keychain.
    @discardableResult
    func saveProfile(name: String, key: String) -> Bool {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        profileName = clean
        UserDefaults.standard.set(clean, forKey: "hermes.profile")
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty {
            profileKey = ""
            Keychain.delete(account: "profile-key")
            return true
        }
        if !k.isEmpty {
            guard Keychain.save(k, account: "profile-key") else { return false }
            profileKey = k
        }
        return !profileKey.isEmpty
    }

    /// Salva a URL raiz e, se vier, a chave do gateway (string vazia mantem a atual).
    @discardableResult
    func saveBaseAndApiKey(base rawBase: String, key: String) -> Bool {
        guard let base = HermesEndpoint.normalizedBase(rawBase) else { return false }
        baseURL = base
        UserDefaults.standard.set(base, forKey: "hermes.baseURL")
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if !k.isEmpty {
            guard Keychain.save(k) else { return false }
            apiKey = k
        }
        configured = !apiKey.isEmpty || !profileKey.isEmpty
        return true
    }

    func disconnect() {
        Keychain.delete()
        Keychain.delete(account: "profile-key")
        apiKey = ""
        profileKey = ""
        baseURL = ""
        profileName = ""
        configured = false
        sessions = []
        modelOptions = nil
        UserDefaults.standard.removeObject(forKey: "hermes.baseURL")
        UserDefaults.standard.removeObject(forKey: "hermes.profile")
    }

    // MARK: - Sessions

    func loadSessions(reset: Bool) async {
        guard configured, !isLoading else { return }
        isLoading = true
        if reset { errorText = nil }
        defer { isLoading = false }
        let start = reset ? 0 : offset
        do {
            let page: SessionsPage = try await getJSON(SessionsPage.self, path: "/api/sessions",
                                                       query: [("limit", "\(pageSize)"), ("offset", "\(start)")])
            if reset {
                sessions = page.data
                offset = page.data.count
            } else {
                let seen = Set(sessions.map { $0.id })
                sessions.append(contentsOf: page.data.filter { !seen.contains($0.id) })
                offset = start + page.data.count
            }
            hasMore = page.hasMore ?? (page.data.count >= pageSize)
            errorText = nil
            Self.writeCache(sessions, file: "sessions.json")
        } catch {
            let msg = (error as? HermesStoreError)?.message ?? error.localizedDescription
            errorText = sessions.isEmpty ? msg : "Sem conexão — mostrando a lista salva. (\(msg))"
        }
    }

    func loadMoreSessions() async {
        guard hasMore, !isLoading, !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        let start = offset
        do {
            let page: SessionsPage = try await getJSON(SessionsPage.self, path: "/api/sessions",
                                                       query: [("limit", "\(pageSize)"), ("offset", "\(start)")])
            let seen = Set(sessions.map { $0.id })
            sessions.append(contentsOf: page.data.filter { !seen.contains($0.id) })
            offset = start + page.data.count
            hasMore = page.hasMore ?? (page.data.count >= pageSize)
            Self.writeCache(sessions, file: "sessions.json")
        } catch {
            errorText = (error as? HermesStoreError)?.message ?? error.localizedDescription
        }
    }

    func createSession() async -> HermesSession? {
        do {
            let env: SessionEnvelope = try await postJSON(SessionEnvelope.self, path: "/api/sessions",
                                                          body: SessionCreateBody())
            sessions.insert(env.session, at: 0)
            return env.session
        } catch {
            errorText = (error as? HermesStoreError)?.message ?? error.localizedDescription
            return nil
        }
    }

    func deleteSession(_ session: HermesSession) async {
        do {
            _ = try await rawRequest(method: "DELETE", path: HermesEndpoint.sessionPath(session.id))
            sessions.removeAll { $0.id == session.id }
        } catch {
            errorText = (error as? HermesStoreError)?.message ?? error.localizedDescription
        }
    }

    func renameSession(_ session: HermesSession, title: String) async {
        do {
            let env: SessionEnvelope = try await postJSON(SessionEnvelope.self, method: "PATCH",
                                                          path: HermesEndpoint.sessionPath(session.id),
                                                          body: SessionPatchBody(title: title))
            if let i = sessions.firstIndex(where: { $0.id == session.id }) {
                sessions[i] = env.session
            }
        } catch {
            errorText = (error as? HermesStoreError)?.message ?? error.localizedDescription
        }
    }

    func togglePin(_ session: HermesSession) async {
        do {
            let env: SessionEnvelope = try await postJSON(SessionEnvelope.self, method: "PATCH",
                                                          path: HermesEndpoint.sessionPath(session.id),
                                                          body: SessionPatchBody(pinned: !(session.pinned ?? false)))
            if let i = sessions.firstIndex(where: { $0.id == session.id }) {
                sessions[i] = env.session
            }
        } catch {
            errorText = (error as? HermesStoreError)?.message ?? error.localizedDescription
        }
    }

    // MARK: - Messages

    /// UMA pagina das mensagens mais recentes (order=latest) — offset 0 e o bloco mais novo.
    /// O ChatModel pede 60 primeiro (abre rapido) e pagina as antigas sob demanda.
    func fetchMessages(sessionId: String, limit: Int = 60,
                       offset: Int = 0) async throws -> (data: [HermesMessage], returned: Int) {
        let lim = min(max(limit, 1), 500)
        let off = max(offset, 0)
        let page: MessagesPage = try await getJSON(
            MessagesPage.self,
            path: HermesEndpoint.sessionPath(sessionId, suffix: "/messages"),
            query: [("limit", "\(lim)"), ("offset", "\(off)"), ("order", "latest")])
        let merged = SessionFilter.mergeMessages([], into: page.data)
        return (merged, page.pagination?.returned ?? page.data.count)
    }

    func cacheMessages(sessionId: String, _ messages: [HermesMessage]) {
        saveMessagesCache(sessionId: sessionId, messages)
    }

    // MARK: - Durable runs (/v1/runs)

    /// Cria um run duravel ligado a sessao. UMA tentativa com timeout curto: quem
    /// repete e o ChatModel, sempre com a mesma Idempotency-Key (nao duplica) e sem
    /// deixar a tela esperando 2 minutos por um socket pendurado.
    func startRun(sessionId: String, input: String, model: String?, provider: String?,
                  idempotencyKey: String, timeout: TimeInterval = 12) async throws -> RunAccepted {
        guard let url = HermesEndpoint.url(base: requestBase, path: "/v1/runs") else {
            throw HermesStoreError.badURL
        }
        let payload = try JSONEncoder().encode(
            RunCreateBody(input: input, sessionId: sessionId, model: model, provider: provider))
        var req = makeRequest(url: url, method: "POST", body: payload, timeout: timeout)
        req.setValue(idempotencyKey, forHTTPHeaderField: "Idempotency-Key")
        let (data, resp) = try await streamSession.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw HermesStoreError.network("Resposta inválida do servidor")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw HermesStoreError.http(http.statusCode,
                                        friendlyError(status: http.statusCode, data: data))
        }
        do {
            return try decoder().decode(RunAccepted.self, from: data)
        } catch {
            throw HermesStoreError.network("Decodificação falhou: \(Self.describe(error))")
        }
    }

    func runStatus(_ runId: String) async throws -> RunStatus {
        try await getJSON(RunStatus.self, path: "/v1/runs/\(runId)")
    }

    // MARK: - Models

    func loadModelOptions() async {
        do {
            modelOptions = try await getJSON(ModelOptions.self, path: "/api/model/options")
        } catch {
            // Silencioso: o seletor simplesmente mostra o modelo da sessão.
        }
    }

    func lockModel(sessionId: String, provider: String, model: String) async -> RuntimeInfo? {
        struct LockResponse: Decodable {
            let runtime: RuntimeInfo?
        }
        do {
            let resp: LockResponse = try await postJSON(LockResponse.self,
                                                        path: HermesEndpoint.sessionPath(sessionId, suffix: "/model"),
                                                        body: ModelLockBody(provider: provider, model: model))
            return resp.runtime
        } catch {
            errorText = (error as? HermesStoreError)?.message ?? error.localizedDescription
            return nil
        }
    }
}
