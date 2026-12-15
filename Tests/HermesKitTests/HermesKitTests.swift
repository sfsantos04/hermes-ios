import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import HermesKit

final class HermesKitTests: XCTestCase {

    private func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }

    // MARK: Models

    func testSessionPageDecodingMatchesGatewayShape() throws {
        let json = """
        {"object":"list","limit":3,"offset":0,"has_more":true,"data":[
          {"id":"2654de0968c3","source":"api_server","user_id":null,"model":"deepseek-flash",
           "title":"Criar app nativo","started_at":1797338983.67,"ended_at":null,"end_reason":null,
           "message_count":46,"tool_call_count":28,"input_tokens":72915,"output_tokens":8739,
           "estimated_cost_usd":0.0194,"actual_cost_usd":null,"api_call_count":18,
           "parent_session_id":null,"last_active":1797339318.31,"preview":"Criar app...",
           "pinned":false,"archived":false,"hidden":false,"has_system_prompt":true,
           "has_model_config":true,"is_internal_child":false},
          {"id":"cron_58d4","source":"cron","model":null,"title":null,"started_at":1797326384.9,
           "message_count":22,"last_active":1797326642.4,"preview":"[IMPORTANT]",
           "pinned":true,"archived":false,"hidden":false}
        ]}
        """
        let page = try decoder().decode(SessionsPage.self, from: Data(json.utf8))
        XCTAssertEqual(page.data.count, 2)
        XCTAssertEqual(page.hasMore, true)
        let first = page.data[0]
        XCTAssertEqual(first.id, "2654de0968c3")
        XCTAssertEqual(first.model, "deepseek-flash")
        XCTAssertEqual(first.messageCount, 46)
        XCTAssertEqual(first.toolCallCount, 28)
        XCTAssertEqual(first.lastActive ?? 0, 1797339318.31, accuracy: 0.01)
        XCTAssertEqual(first.estimatedCostUsd ?? 0, 0.0194, accuracy: 0.0001)
        XCTAssertEqual(first.pinned, false)
        XCTAssertEqual(first.isCron, false)
        XCTAssertEqual(first.displayTitle, "Criar app nativo")

        let second = page.data[1]
        XCTAssertEqual(second.isCron, true)
        XCTAssertEqual(second.pinned, true)
        XCTAssertNil(second.model)
        XCTAssertEqual(second.displayTitle, "[IMPORTANT]")
    }

    func testMessageDecodingToolCallsAndToolRole() throws {
        let json = """
        {"object":"list","session_id":"s1","pagination":{"limit":500,"offset":0,"order":"latest","returned":3},
         "data":[
          {"id":1,"session_id":"s1","role":"user","content":"Oi","tool_call_id":null,"tool_calls":null,
           "tool_name":null,"timestamp":1797339336.61,"token_count":null,"finish_reason":null,"reasoning":null,"display_kind":null},
          {"id":2,"session_id":"s1","role":"assistant","content":"","tool_call_id":null,
           "tool_calls":[{"id":"call_1","call_id":"call_1","type":"function",
             "function":{"name":"terminal","arguments":"{\\"command\\":\\"ls\\"}"}}],
           "tool_name":null,"timestamp":1797339337.0,"finish_reason":"tool_calls","reasoning":"vou listar"},
          {"id":3,"session_id":"s1","role":"tool","content":"{\\"output\\":\\"ok\\"}","tool_call_id":"call_1",
           "tool_name":"terminal","timestamp":1797339338.0}
         ]}
        """
        let page = try decoder().decode(MessagesPage.self, from: Data(json.utf8))
        XCTAssertEqual(page.data.count, 3)
        XCTAssertEqual(page.pagination?.returned, 3)
        XCTAssertEqual(page.data[0].content, "Oi")
        XCTAssertEqual(page.data[1].toolCalls?.first?.name, "terminal")
        XCTAssertEqual(page.data[1].toolCalls?.first?.arguments, "{\"command\":\"ls\"}")
        XCTAssertEqual(page.data[1].reasoning, "vou listar")
        XCTAssertEqual(page.data[2].role, "tool")
        XCTAssertEqual(page.data[2].toolName, "terminal")
        XCTAssertEqual(page.data[2].toolCallId, "call_1")
    }

    func testMessageDecodingArrayContentBecomesText() throws {
        let json = """
        {"role":"assistant","content":[{"type":"text","text":"Olá "},{"type":"text","text":"mundo"}]}
        """
        let msg = try decoder().decode(HermesMessage.self, from: Data(json.utf8))
        XCTAssertEqual(msg.content, "Olá mundo")
    }

    func testMissingContentDecodesEmpty() throws {
        let json = """
        {"id":9,"role":"assistant","tool_calls":[],"finish_reason":"stop"}
        """
        let msg = try decoder().decode(HermesMessage.self, from: Data(json.utf8))
        XCTAssertEqual(msg.content, "")
        XCTAssertEqual(msg.role, "assistant")
    }

    func testModelOptionsDecodingIsLenientOnModels() throws {
        let json = """
        {"model":"deepseek-flash","provider":"deepseek","providers":[
          {"slug":"nous","name":"Nous Portal","is_current":false,"is_user_defined":false,
           "models":["anthropic/claude-fable-5.2","deepseek/deepseek-v4.1-flash"],"total_models":61,
           "source":"builtin","authenticated":true,"pricing":{},"free_tier":false,
           "unavailable_models":[],"capabilities":{},"featured_models":[]},
          {"slug":"fireworks","name":"Fireworks AI","is_current":false,"models":[],
           "authenticated":false,"auth_type":"api_key","key_env":"FIREWORKS_API_KEY","warning":"sem chave"},
          {"slug":"weird","name":"Weird","models":[{"id":"x"}],"authenticated":true}
        ]}
        """
        let options = try decoder().decode(ModelOptions.self, from: Data(json.utf8))
        XCTAssertEqual(options.model, "deepseek-flash")
        XCTAssertEqual(options.provider, "deepseek")
        XCTAssertEqual(options.providers.count, 3)
        XCTAssertEqual(options.providers[0].models.count, 2)
        XCTAssertEqual(options.providers[0].authenticated, true)
        XCTAssertEqual(options.providers[1].models, [])
        XCTAssertEqual(options.providers[2].models, [])
    }

    func testErrorEnvelopeShapes() throws {
        let a = try decoder().decode(APIErrorBody.self, from: Data("{\"detail\":\"Session not found\"}".utf8))
        XCTAssertEqual(a.text, "Session not found")
        let b = try decoder().decode(APIErrorBody.self,
            from: Data("{\"error\":{\"message\":\"Missing 'message' field\",\"code\":\"missing_message\"}}".utf8))
        XCTAssertEqual(b.text, "Missing 'message' field")
    }

    // MARK: SSE

    func testSSEParserFullFramesAndKeepalive() {
        var parser = SSEParser()
        let chunk = ": keepalive\n\nevent: assistant.delta\ndata: {\"delta\":\"[A\"}\n\nevent: assistant.delta\ndata: {\"delta\":\"]\"}\n\n"
        let events = parser.consume(chunk: chunk)
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(events[0].event, "assistant.delta")
        XCTAssertEqual(events[0].data, "{\"delta\":\"[A\"}")
        XCTAssertEqual(events[1].data, "{\"delta\":\"]\"}")
    }

    func testSSEParserCRLFAndMultilineData() {
        var parser = SSEParser()
        var got: [SSEEvent] = []
        for line in ["event: approval.request\r", "data: {\"run_id\":\"run_1\",\r",
                     "data: \"command\":\"ls\"}\r", "\r"] {
            if let ev = parser.consume(line: line) { got.append(ev) }
        }
        XCTAssertEqual(got.count, 1)
        XCTAssertEqual(got[0].event, "approval.request")
        XCTAssertEqual(got[0].data, "{\"run_id\":\"run_1\",\n\"command\":\"ls\"}")
    }

    func testSSEParserIgnoresEmptyFrameAndComments() {
        var parser = SSEParser()
        XCTAssertNil(parser.consume(line: ""))
        XCTAssertNil(parser.consume(line: ": keepalive"))
        XCTAssertNil(parser.consume(line: "id: 7"))
        XCTAssertNil(parser.consume(line: "event: done"))
        let ev = parser.consume(line: "data: {}")
        XCTAssertNil(ev)
        let done = parser.consume(line: "")
        XCTAssertEqual(done?.event, "done")
        XCTAssertEqual(done?.data, "{}")
    }

    func testSSEParserLineSplitAcrossChunksIsCallerResponsibility() {
        // O app monta linhas por byte 0x0A; aqui garantimos que eventos sem
        // linha vazia final ainda nao disparam.
        var parser = SSEParser()
        XCTAssertNil(parser.consume(line: "event: run.completed"))
        XCTAssertNil(parser.consume(line: "data: {\"session_id\":\"s1\"}"))
        let ev = parser.consume(line: "")
        XCTAssertEqual(ev?.event, "run.completed")
    }

    func testStreamPayloadsDecode() {
        let approval = SSEEvent(event: "approval.request",
            data: "{\"run_id\":\"run_x\",\"command\":\"rm -rf /tmp/x\",\"choices\":[\"once\",\"deny\"],\"message_id\":\"m1\"}")
        let a = SSEPayloadDecoder.decode(EventApproval.self, from: approval)
        XCTAssertEqual(a?.runId, "run_x")
        XCTAssertEqual(a?.command, "rm -rf /tmp/x")
        XCTAssertEqual(a?.choices, ["once", "deny"])

        let started = SSEEvent(event: "message.started",
            data: "{\"message\":{\"id\":\"msg_1\",\"role\":\"assistant\"},\"session_id\":\"s1\",\"run_id\":\"run_y\",\"seq\":2}")
        let m = SSEPayloadDecoder.decode(EventMessage.self, from: started)
        XCTAssertEqual(m?.runId, "run_y")
        XCTAssertEqual(m?.message?.id, "msg_1")

        let completed = SSEEvent(event: "assistant.completed",
            data: "{\"session_id\":\"s1\",\"message_id\":\"msg_1\",\"content\":\"[A] OK\",\"completed\":true,\"partial\":false,\"interrupted\":false,\"runtime\":{\"provider\":\"deepseek\",\"model\":\"deepseek-flash\",\"route_source\":\"global\"}}")
        let c = SSEPayloadDecoder.decode(EventCompleted.self, from: completed)
        XCTAssertEqual(c?.content, "[A] OK")
        XCTAssertEqual(c?.runtime?.model, "deepseek-flash")
        XCTAssertEqual(c?.completed, true)

        let tool = SSEEvent(event: "tool.progress",
            data: "{\"message_id\":\"msg_1\",\"tool_name\":\"_thinking\",\"delta\":\"analisando\"}")
        let t = SSEPayloadDecoder.decode(EventTool.self, from: tool)
        XCTAssertEqual(t?.toolName, "_thinking")
        XCTAssertEqual(t?.delta, "analisando")

        let error = SSEEvent(event: "error", data: "{\"message\":\"falhou\"}")
        XCTAssertEqual(SSEPayloadDecoder.decode(EventError.self, from: error)?.message, "falhou")
    }

    // MARK: Markdown

    func testMarkdownBlocksFences() {
        let text = "Oi\n\nVeja:\n```swift\nlet x = 1\nprint(x)\n```\nFim"
        let blocks = MarkdownParser.blocks(text)
        XCTAssertEqual(blocks.count, 3)
        XCTAssertEqual(blocks[0], .paragraph("Oi\n\nVeja:"))
        XCTAssertEqual(blocks[1], .code(language: "swift", text: "let x = 1\nprint(x)"))
        XCTAssertEqual(blocks[2], .paragraph("Fim"))
    }

    func testMarkdownBlocksOpenFenceDuringStreaming() {
        let blocks = MarkdownParser.blocks("Gerando:\n```python\nfor i in range(3):")
        XCTAssertEqual(blocks.count, 2)
        XCTAssertEqual(blocks[1], .code(language: "python", text: "for i in range(3):"))
    }

    func testMarkdownBlocksEmptyAndPlain() {
        XCTAssertEqual(MarkdownParser.blocks(""), [])
        XCTAssertEqual(MarkdownParser.blocks("linha 1\nlinha 2"), [.paragraph("linha 1\nlinha 2")])
    }

    // MARK: Filter

    private func makeSession(id: String, title: String?, preview: String? = nil, source: String = "api_server",
                             pinned: Bool = false, archived: Bool = false, lastActive: Double) -> HermesSession {
        let titleJSON = title.map { "\"\($0)\"" } ?? "null"
        let previewJSON = preview.map { "\"\($0)\"" } ?? "null"
        let json = "{\"id\":\"\(id)\",\"source\":\"\(source)\",\"title\":\(titleJSON),"
            + "\"preview\":\(previewJSON),\"pinned\":\(pinned),\"archived\":\(archived),"
            + "\"last_active\":\(lastActive),\"message_count\":3}"
        return try! decoder().decode(HermesSession.self, from: Data(json.utf8))
    }

    func testFilterHidesCronByDefaultAndOrdersPinnedFirst() {
        let sessions = [
            makeSession(id: "a", title: "Chat A", lastActive: 300),
            makeSession(id: "cron", title: "cron job", source: "cron", lastActive: 400),
            makeSession(id: "b", title: "Chat B", pinned: true, lastActive: 100),
            makeSession(id: "arch", title: "Arquivada", archived: true, lastActive: 500),
        ]
        let visible = SessionFilter.apply(sessions, query: "", showCron: false)
        XCTAssertEqual(visible.map { $0.id }, ["b", "a"])
        let withCron = SessionFilter.apply(sessions, query: "", showCron: true)
        XCTAssertEqual(withCron.map { $0.id }, ["b", "cron", "a"])
    }

    func testFilterQueryMatchesTitlePreviewAndIsCaseInsensitive() {
        let sessions = [
            makeSession(id: "a", title: "Usar Canais Vivo", lastActive: 300),
            makeSession(id: "b", title: "Filme", preview: "baixar legenda", lastActive: 100),
        ]
        XCTAssertEqual(SessionFilter.apply(sessions, query: "vivo", showCron: false).map { $0.id }, ["a"])
        XCTAssertEqual(SessionFilter.apply(sessions, query: "LEGENDA", showCron: false).map { $0.id }, ["b"])
        XCTAssertEqual(SessionFilter.apply(sessions, query: "nada", showCron: false).count, 0)
    }

    func testMergeOlderDeduplicatesSessionsAndMessages() {
        let newer = [makeSession(id: "b", title: "B", lastActive: 200), makeSession(id: "a", title: "A", lastActive: 100)]
        let older = [makeSession(id: "c", title: "C", lastActive: 50), makeSession(id: "a", title: "A", lastActive: 100)]
        XCTAssertEqual(SessionFilter.mergeOlder(older, into: newer).map { $0.id }, ["c", "b", "a"])

        func msg(_ id: Int) -> HermesMessage {
            try! decoder().decode(HermesMessage.self, from: Data("{\"id\":\(id),\"role\":\"user\",\"content\":\"x\"}".utf8))
        }
        let merged = SessionFilter.mergeMessages([msg(1), msg(2), msg(3)], into: [msg(2), msg(3), msg(4)])
        XCTAssertEqual(merged.compactMap { $0.id }, [1, 2, 3, 4])
    }

    // MARK: Endpoint / Format / Bodies

    func testEndpointNormalizationAndQuery() {
        XCTAssertEqual(HermesEndpoint.normalizedBase(" 10.0.0.10:8642/ "), "http://10.0.0.10:8642")
        XCTAssertEqual(HermesEndpoint.normalizedBase("https://hermes.example.com///"), "https://hermes.example.com")
        XCTAssertNil(HermesEndpoint.normalizedBase("   "))
        let url = HermesEndpoint.url(base: "http://host:8642/", path: "/api/sessions",
                                     query: [("limit", "50"), ("offset", "0")])
        XCTAssertEqual(url?.absoluteString, "http://host:8642/api/sessions?limit=50&offset=0")
        let prefixed = HermesEndpoint.url(base: "http://host:8642/p/deekseek/", path: "/api/sessions",
                                          query: [("limit", "5")])
        XCTAssertEqual(prefixed?.absoluteString, "http://host:8642/p/deekseek/api/sessions?limit=5")
        XCTAssertEqual(HermesEndpoint.sessionPath("abc", suffix: "/messages"), "/api/sessions/abc/messages")
    }

    func testRelativeTimeAndApprovalLabels() {
        let now = 1_000_000.0
        XCTAssertEqual(HermesFormat.relativeTime(now - 10, now: now), "agora")
        XCTAssertEqual(HermesFormat.relativeTime(now - 300, now: now), "5 min")
        XCTAssertEqual(HermesFormat.relativeTime(now - 7200, now: now), "2 h")
        XCTAssertEqual(HermesFormat.relativeTime(now - 3 * 86400, now: now), "3 d")
        XCTAssertEqual(HermesFormat.relativeTime(nil, now: now), "")
        XCTAssertEqual(HermesFormat.approvalLabel("once"), "Aprovar")
        XCTAssertEqual(HermesFormat.approvalLabel("deny"), "Negar")
        XCTAssertTrue(HermesFormat.isDeny("deny"))
    }

    func testRequestBodyEncodingUsesWireNamesAndOmitsNil() throws {
        let approval = try JSONEncoder().encode(ApprovalBody(choice: "once", requestId: "req_1"))
        let approvalJSON = String(decoding: approval, as: UTF8.self)
        XCTAssertTrue(approvalJSON.contains("\"choice\":\"once\""))
        XCTAssertTrue(approvalJSON.contains("\"request_id\":\"req_1\""))

        let chat = try JSONEncoder().encode(ChatBody(message: "oi"))
        let chatJSON = String(decoding: chat, as: UTF8.self)
        XCTAssertEqual(chatJSON, "{\"message\":\"oi\"}")

        let chatWithModel = try JSONEncoder().encode(ChatBody(message: "oi", model: "deepseek-flash", provider: "deepseek"))
        let modelJSON = String(decoding: chatWithModel, as: UTF8.self)
        XCTAssertTrue(modelJSON.contains("\"model\":\"deepseek-flash\""))
        XCTAssertTrue(modelJSON.contains("\"provider\":\"deepseek\""))
    }

    func testRetryPolicyClassifiesTransientFailures() {
        XCTAssertTrue(RetryPolicy.isTransientStatus(503))
        XCTAssertTrue(RetryPolicy.isTransientStatus(429))
        XCTAssertTrue(RetryPolicy.isTransientStatus(408))
        XCTAssertFalse(RetryPolicy.isTransientStatus(401))
        XCTAssertFalse(RetryPolicy.isTransientStatus(404))
        XCTAssertTrue(RetryPolicy.isTransient(URLError(.timedOut)))
        XCTAssertTrue(RetryPolicy.isTransient(URLError(.networkConnectionLost)))
        XCTAssertFalse(RetryPolicy.isTransient(URLError(.cancelled)))
        XCTAssertFalse(RetryPolicy.isTransient(URLError(.badURL)))
        XCTAssertEqual(RetryPolicy.delaysSeconds.count, 2)
    }

    func testRunModelsDecodeAndEncode() throws {
        let accepted = try decoder().decode(RunAccepted.self,
            from: Data("{\"run_id\":\"run_abc\",\"status\":\"started\",\"replayed\":false}".utf8))
        XCTAssertEqual(accepted.runId, "run_abc")
        XCTAssertEqual(accepted.replayed, false)

        let body = String(decoding: try JSONEncoder().encode(
            RunCreateBody(input: "oi", sessionId: "s1", model: "m", provider: "p")), as: UTF8.self)
        XCTAssertTrue(body.contains("\"input\":\"oi\""))
        XCTAssertTrue(body.contains("\"session_id\":\"s1\""))
        XCTAssertTrue(body.contains("\"model\":\"m\""))
        XCTAssertTrue(body.contains("\"provider\":\"p\""))

        // Multi-part: texto + imagem data URL no formato OpenAI (role/content array).
        let withImage = try JSONEncoder().encode(
            RunCreateBody(text: "veja", images: ["data:image/jpeg;base64,AAAA"],
                          sessionId: "s1", model: "m", provider: "pr"))
        let obj = try XCTUnwrap(try JSONSerialization.jsonObject(with: withImage) as? [String: Any])
        let arr = try XCTUnwrap(obj["input"] as? [[String: Any]])
        XCTAssertEqual(arr.first?["role"] as? String, "user")
        let content = try XCTUnwrap(arr.first?["content"] as? [[String: Any]])
        XCTAssertEqual(content.first?["type"] as? String, "text")
        XCTAssertEqual(content.first?["text"] as? String, "veja")
        XCTAssertEqual(content.last?["type"] as? String, "image_url")
        let img = try XCTUnwrap(content.last?["image_url"] as? [String: Any])
        XCTAssertEqual(img["url"] as? String, "data:image/jpeg;base64,AAAA")

        // Sem imagens continua mandando input como string.
        let plain = try JSONEncoder().encode(RunCreateBody(text: "oi", images: [], sessionId: nil))
        let plainObj = try XCTUnwrap(try JSONSerialization.jsonObject(with: plain) as? [String: Any])
        XCTAssertEqual(plainObj["input"] as? String, "oi")

        let env = SSEPayloadDecoder.decode(RunEnvelope.self, from: SSEEvent(event: "message",
            data: "{\"event\":\"message.delta\",\"run_id\":\"run_abc\",\"timestamp\":1797349250.0,\"delta\":\"oi\",\"seq\":3}"))
        XCTAssertEqual(env?.event, "message.delta")
        XCTAssertEqual(env?.seq, 3)

        let tool = SSEPayloadDecoder.decode(RunToolEvent.self, from: SSEEvent(event: "message",
            data: "{\"event\":\"tool.completed\",\"run_id\":\"r\",\"tool\":\"terminal\",\"duration\":0.42,\"error\":false,\"preview\":\"ok\",\"seq\":4}"))
        XCTAssertEqual(tool?.tool, "terminal")
        XCTAssertEqual(tool?.error, false)
        XCTAssertEqual(tool?.duration ?? 0, 0.42, accuracy: 0.001)

        let approval = SSEPayloadDecoder.decode(RunApprovalEvent.self, from: SSEEvent(event: "message",
            data: "{\"event\":\"approval.request\",\"run_id\":\"r\",\"command\":\"rm -rf /tmp/x\",\"choices\":[\"once\",\"deny\"],\"seq\":5}"))
        XCTAssertEqual(approval?.runId, "r")
        XCTAssertEqual(approval?.command, "rm -rf /tmp/x")
        XCTAssertEqual(approval?.choices, ["once", "deny"])

        let term = SSEPayloadDecoder.decode(RunTerminalEvent.self, from: SSEEvent(event: "message",
            data: "{\"event\":\"run.completed\",\"run_id\":\"r\",\"completed\":true,\"partial\":false,\"interrupted\":false,\"output\":\"[A] OK\",\"runtime\":{\"provider\":\"deepseek\",\"model\":\"deepseek-flash\"},\"seq\":6}"))
        XCTAssertEqual(term?.output, "[A] OK")
        XCTAssertEqual(term?.runtime?.model, "deepseek-flash")

        let status = try decoder().decode(RunStatus.self, from: Data(
            "{\"object\":\"hermes.run\",\"run_id\":\"r\",\"status\":\"completed\",\"session_id\":\"s1\",\"completed\":true,\"partial\":false,\"interrupted\":false,\"output\":\"[A] OK\",\"runtime\":{\"provider\":\"deepseek\",\"model\":\"deepseek-flash\"}}".utf8))
        XCTAssertEqual(status.status, "completed")
        XCTAssertEqual(status.output, "[A] OK")
        XCTAssertEqual(status.sessionId, "s1")
    }

    func testSessionAndMessageRoundTripThroughCacheEncoder() throws {
        let session = makeSession(id: "a", title: "Conversa", preview: "p", pinned: true, lastActive: 300)
        let data = try JSONEncoder().encode(session)
        let back = try decoder().decode(HermesSession.self, from: data)
        XCTAssertEqual(back.id, "a")
        XCTAssertEqual(back.title, "Conversa")
        XCTAssertEqual(back.pinned, true)
        XCTAssertEqual(back.lastActive ?? 0, 300, accuracy: 0.001)

        let msg = try decoder().decode(HermesMessage.self, from: Data(
            "{\"id\":7,\"session_id\":\"a\",\"role\":\"tool\",\"content\":\"saida\",\"tool_name\":\"terminal\",\"tool_call_id\":\"c1\"}".utf8))
        let mdata = try JSONEncoder().encode(msg)
        let mback = try decoder().decode(HermesMessage.self, from: mdata)
        XCTAssertEqual(mback.id, 7)
        XCTAssertEqual(mback.content, "saida")
        XCTAssertEqual(mback.toolName, "terminal")
        XCTAssertEqual(mback.toolCallId, "c1")
    }
}
