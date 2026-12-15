import Foundation

public struct SSEEvent: Equatable {
    public let event: String
    public let data: String

    public init(event: String, data: String) {
        self.event = event
        self.data = data
    }
}

/// Parser de Server-Sent Events linha a linha.
/// Aceita `event:`, `data:` (varias linhas), comentarios `:` (keepalive) e CRLF.
public struct SSEParser {
    private var eventName: String?
    private var dataLines: [String] = []

    public init() {}

    public mutating func consume(line rawLine: String) -> SSEEvent? {
        var line = rawLine
        if line.hasSuffix("\r") { line.removeLast() }

        if line.isEmpty {
            guard !dataLines.isEmpty else {
                eventName = nil
                return nil
            }
            let ev = SSEEvent(event: eventName ?? "message",
                              data: dataLines.joined(separator: "\n"))
            eventName = nil
            dataLines = []
            return ev
        }

        if line.hasPrefix(":") {
            return nil
        }

        guard let colon = line.firstIndex(of: ":") else {
            if line == "data" { dataLines.append("") }
            return nil
        }

        let field = String(line[line.startIndex..<colon])
        var value = String(line[line.index(after: colon)...])
        if value.hasPrefix(" ") { value.removeFirst() }

        switch field {
        case "event":
            eventName = value
        case "data":
            dataLines.append(value)
        default:
            break
        }
        return nil
    }

    /// Alimenta um bloco inteiro (util em testes e em fontes que entregam texto).
    public mutating func consume(chunk: String) -> [SSEEvent] {
        var out: [SSEEvent] = []
        var current = ""
        for ch in chunk {
            if ch == "\n" {
                if let ev = consume(line: current) { out.append(ev) }
                current = ""
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty, let ev = consume(line: current) { out.append(ev) }
        return out
    }
}

public enum SSEPayloadDecoder {
    public static func decode<T: Decodable>(_ type: T.Type, from event: SSEEvent) -> T? {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try? decoder.decode(type, from: Data(event.data.utf8))
    }
}
