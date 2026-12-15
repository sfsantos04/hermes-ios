import Foundation

public enum HermesEndpoint {
    /// Normaliza o endereco digitado pelo usuario: tira espaco/barra final e
    /// completa o esquema quando ausente. Devolve nil se nao houver host.
    public static func normalizedBase(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return nil }
        if !s.lowercased().hasPrefix("http://") && !s.lowercased().hasPrefix("https://") {
            s = "http://" + s
        }
        while s.hasSuffix("/") { s.removeLast() }
        guard let url = URL(string: s), let host = url.host, !host.isEmpty else { return nil }
        return s
    }

    public static func url(base: String, path: String, query: [(String, String)] = []) -> URL? {
        guard let norm = normalizedBase(base) else { return nil }
        guard var comps = URLComponents(string: norm) else { return nil }
        // Preserva o prefixo do base (ex.: /p/deekseek) para perfis multiplexados.
        var basePath = comps.path
        while basePath.hasSuffix("/") { basePath.removeLast() }
        comps.path = basePath + path
        if !query.isEmpty {
            comps.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        }
        return comps.url
    }

    public static func sessionPath(_ id: String, suffix: String = "") -> String {
        "/api/sessions/\(id)\(suffix)"
    }
}
