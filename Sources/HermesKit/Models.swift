import Foundation

// MARK: - Sessions

public struct HermesSession: Codable, Identifiable, Hashable {
    public let id: String
    public let source: String?
    public let model: String?
    public let title: String?
    public let startedAt: Double?
    public let endedAt: Double?
    public let endReason: String?
    public let messageCount: Int?
    public let toolCallCount: Int?
    public let inputTokens: Int?
    public let outputTokens: Int?
    public let estimatedCostUsd: Double?
    public let lastActive: Double?
    public let preview: String?
    public let pinned: Bool?
    public let archived: Bool?
    public let hidden: Bool?
    public let hasSystemPrompt: Bool?
    public let isInternalChild: Bool?

    public var displayTitle: String {
        let t = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { return t }
        let p = (preview ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !p.isEmpty { return String(p.prefix(80)) }
        return "Sem título"
    }

    public var activityTime: Double {
        lastActive ?? startedAt ?? 0
    }

    public var isCron: Bool {
        source == "cron"
    }
}

public struct SessionsPage: Decodable {
    public let data: [HermesSession]
    public let limit: Int?
    public let offset: Int?
    public let hasMore: Bool?
}

// MARK: - Messages

public struct ContentPart: Decodable {
    public let type: String?
    public let text: String?
}

public struct FunctionCall: Codable, Hashable {
    public let name: String?
    public let arguments: String?
}

public struct ToolCall: Codable, Hashable, Identifiable {
    public let id: String?
    public let callId: String?
    public let type: String?
    public let function: FunctionCall?

    public var stableId: String { callId ?? id ?? "tool-call" }
    public var name: String { function?.name ?? "tool" }
    public var arguments: String { function?.arguments ?? "" }
}

public struct HermesMessage: Codable, Identifiable, Hashable {
    public let id: Int?
    public let role: String
    public let content: String
    public let toolCallId: String?
    public let toolCalls: [ToolCall]?
    public let toolName: String?
    public let timestamp: Double?
    public let tokenCount: Int?
    public let finishReason: String?
    public let reasoning: String?
    public let displayKind: String?

    enum CodingKeys: String, CodingKey {
        case id, role, content, toolCallId, toolCalls, toolName, timestamp, tokenCount
        case finishReason, reasoning, reasoningContent, displayKind
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(Int.self, forKey: .id)
        role = (try c.decodeIfPresent(String.self, forKey: .role)) ?? "assistant"

        if let s = try? c.decode(String.self, forKey: .content) {
            content = s
        } else if let parts = try? c.decode([ContentPart].self, forKey: .content) {
            content = parts.compactMap { $0.text }.joined()
        } else {
            content = ""
        }

        toolCallId = try c.decodeIfPresent(String.self, forKey: .toolCallId)
        toolCalls = try c.decodeIfPresent([ToolCall].self, forKey: .toolCalls)
        toolName = try c.decodeIfPresent(String.self, forKey: .toolName)
        timestamp = try c.decodeIfPresent(Double.self, forKey: .timestamp)
        tokenCount = try c.decodeIfPresent(Int.self, forKey: .tokenCount)
        finishReason = try c.decodeIfPresent(String.self, forKey: .finishReason)
        let r1 = try c.decodeIfPresent(String.self, forKey: .reasoning)
        let r2 = try c.decodeIfPresent(String.self, forKey: .reasoningContent)
        reasoning = (r1?.isEmpty == false ? r1 : r2)
        displayKind = try c.decodeIfPresent(String.self, forKey: .displayKind)
    }

    public init(role: String, content: String, timestamp: Double? = nil, reasoning: String? = nil) {
        self.id = nil
        self.role = role
        self.content = content
        self.toolCallId = nil
        self.toolCalls = nil
        self.toolName = nil
        self.timestamp = timestamp
        self.tokenCount = nil
        self.finishReason = nil
        self.reasoning = reasoning
        self.displayKind = nil
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(id, forKey: .id)
        try c.encode(role, forKey: .role)
        try c.encode(content, forKey: .content)
        try c.encodeIfPresent(toolCallId, forKey: .toolCallId)
        try c.encodeIfPresent(toolCalls, forKey: .toolCalls)
        try c.encodeIfPresent(toolName, forKey: .toolName)
        try c.encodeIfPresent(timestamp, forKey: .timestamp)
        try c.encodeIfPresent(tokenCount, forKey: .tokenCount)
        try c.encodeIfPresent(finishReason, forKey: .finishReason)
        try c.encodeIfPresent(reasoning, forKey: .reasoning)
        try c.encodeIfPresent(displayKind, forKey: .displayKind)
    }
}

public struct Pagination: Decodable {
    public let limit: Int?
    public let offset: Int?
    public let order: String?
    public let returned: Int?
}

public struct MessagesPage: Decodable {
    public let sessionId: String?
    public let data: [HermesMessage]
    public let pagination: Pagination?
}

// MARK: - Model options

public struct ProviderOption: Decodable, Identifiable, Hashable {
    public let slug: String
    public let name: String?
    public let isCurrent: Bool?
    public let models: [String]
    public let authenticated: Bool?

    public var id: String { slug }

    enum CodingKeys: String, CodingKey {
        case slug, name, isCurrent, models, authenticated
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        slug = (try c.decodeIfPresent(String.self, forKey: .slug)) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name)
        isCurrent = try c.decodeIfPresent(Bool.self, forKey: .isCurrent)
        authenticated = try c.decodeIfPresent(Bool.self, forKey: .authenticated)
        if let arr = try? c.decode([String].self, forKey: .models) {
            models = arr
        } else {
            models = []
        }
    }
}

public struct ModelOptions: Decodable {
    public let providers: [ProviderOption]
    public let model: String?
    public let provider: String?
}

// MARK: - Stream event payloads

public struct MessageStub: Decodable {
    public let id: String?
    public let role: String?
}

public struct EventMessage: Decodable {
    public let message: MessageStub?
    public let sessionId: String?
    public let runId: String?
    public let messageId: String?
}

public struct EventDelta: Decodable {
    public let delta: String?
    public let text: String?
    public let messageId: String?
}

public struct EventTool: Decodable {
    public let toolName: String?
    public let preview: String?
    public let delta: String?
    public let messageId: String?
}

public struct EventApproval: Decodable {
    public let runId: String?
    public let command: String?
    public let description: String?
    public let choices: [String]?
    public let requestId: String?
    public let messageId: String?
}

public struct RuntimeInfo: Decodable, Hashable {
    public let provider: String?
    public let model: String?
    public let routeSource: String?
}

public struct EventCompleted: Decodable {
    public let content: String?
    public let sessionId: String?
    public let messageId: String?
    public let runtime: RuntimeInfo?
    public let completed: Bool?
    public let partial: Bool?
    public let interrupted: Bool?
    public let error: String?
    public let failure: String?
    public let reason: String?
    public let cancelled: Bool?
}

public struct EventError: Decodable {
    public let message: String?
    public let code: String?
}

// MARK: - Error envelope

public struct APIErrorBody: Decodable {
    public struct Detail: Decodable {
        public let message: String?
        public let code: String?
    }

    public let error: Detail?
    public let detail: String?
    public let message: String?
    public let code: String?

    public var text: String {
        if let m = error?.message, !m.isEmpty { return m }
        if let d = detail, !d.isEmpty { return d }
        if let m = message, !m.isEmpty { return m }
        if let c = code, !c.isEmpty { return c }
        return ""
    }
}

// MARK: - Request bodies

public struct SessionCreateBody: Encodable {
    public let title: String?
    public init(title: String? = nil) { self.title = title }
}

public struct SessionPatchBody: Encodable {
    public let title: String?
    public let pinned: Bool?
    public init(title: String? = nil, pinned: Bool? = nil) {
        self.title = title
        self.pinned = pinned
    }
}

public struct ChatBody: Encodable {
    public let message: String
    public let model: String?
    public let provider: String?
    public init(message: String, model: String? = nil, provider: String? = nil) {
        self.message = message
        self.model = model
        self.provider = provider
    }
}

public struct ModelLockBody: Encodable {
    public let provider: String
    public let model: String
}

public struct ApprovalBody: Encodable {
    public let choice: String
    public let requestId: String?

    enum CodingKeys: String, CodingKey {
        case choice
        case requestId = "request_id"
    }

    public init(choice: String, requestId: String? = nil) {
        self.choice = choice
        self.requestId = requestId
    }
}

// MARK: - Durable runs (/v1/runs)

public struct RunInputPart: Encodable {
    public let type: String
    public let text: String?
    public let imageURL: String?

    enum CodingKeys: String, CodingKey { case type, text, imageURL = "image_url" }
    private enum ImageKeys: String, CodingKey { case url }

    public static func makeText(_ value: String) -> RunInputPart {
        RunInputPart(type: "text", text: value, imageURL: nil)
    }

    public static func makeImage(dataURL: String) -> RunInputPart {
        RunInputPart(type: "image_url", text: nil, imageURL: dataURL)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(type, forKey: .type)
        if let text { try c.encode(text, forKey: .text) }
        if let imageURL {
            var img = c.nestedContainer(keyedBy: ImageKeys.self, forKey: .imageURL)
            try img.encode(imageURL, forKey: .url)
        }
    }
}

public struct RunCreateBody: Encodable {
    public let inputText: String
    public let parts: [RunInputPart]?
    public let sessionId: String?
    public let model: String?
    public let provider: String?

    enum CodingKeys: String, CodingKey {
        case input
        case sessionId = "session_id"
        case model, provider
    }
    private enum MessageKeys: String, CodingKey { case role, content }

    public init(input: String, sessionId: String?, model: String? = nil, provider: String? = nil) {
        self.inputText = input
        self.parts = nil
        self.sessionId = sessionId
        self.model = model
        self.provider = provider
    }

    /// Multi-part input (texto + imagens data URL) aceito por /v1/runs.
    public init(text: String, images: [String], sessionId: String?, model: String? = nil,
                provider: String? = nil) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var list: [RunInputPart] = [.makeText(trimmed.isEmpty ? "Analise a imagem anexada." : trimmed)]
        list.append(contentsOf: images.map { RunInputPart.makeImage(dataURL: $0) })
        self.inputText = text
        self.parts = images.isEmpty ? nil : list
        self.sessionId = sessionId
        self.model = model
        self.provider = provider
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if let parts, !parts.isEmpty {
            var arr = c.nestedUnkeyedContainer(forKey: .input)
            var msg = arr.nestedContainer(keyedBy: MessageKeys.self)
            try msg.encode("user", forKey: .role)
            try msg.encode(parts, forKey: .content)
        } else {
            try c.encode(inputText, forKey: .input)
        }
        try c.encodeIfPresent(sessionId, forKey: .sessionId)
        try c.encodeIfPresent(model, forKey: .model)
        try c.encodeIfPresent(provider, forKey: .provider)
    }
}

public struct RunAccepted: Decodable {
    public let runId: String
    public let status: String?
    public let replayed: Bool?
}

public struct RunStatus: Decodable {
    public let runId: String?
    public let status: String?
    public let output: String?
    public let error: String?
    public let completed: Bool?
    public let partial: Bool?
    public let interrupted: Bool?
    public let sessionId: String?
    public let runtime: RuntimeInfo?
}

public struct RunEnvelope: Decodable {
    public let event: String?
    public let seq: Int?
}

public struct RunDeltaEvent: Decodable {
    public let delta: String?
}

public struct RunTextEvent: Decodable {
    public let text: String?
}

public struct RunToolEvent: Decodable {
    public let tool: String?
    public let preview: String?
    public let duration: Double?
    public let error: Bool?
}

public struct RunApprovalEvent: Decodable {
    public let runId: String?
    public let command: String?
    public let description: String?
    public let choices: [String]?
    public let requestId: String?
    public let messageId: String?
}

public struct RunTerminalEvent: Decodable {
    public let output: String?
    public let error: String?
    public let completed: Bool?
    public let partial: Bool?
    public let interrupted: Bool?
    public let reason: String?
    public let failure: String?
    public let runtime: RuntimeInfo?
    public let messageId: String?
}
