import Foundation

public enum SessionFilter {
    /// Filtra e ordena a lista de sessoes para a tela inicial.
    /// Mantem a ordem do servidor (mais recente primeiro), mas fixadas sobem ao topo.
    public static func apply(_ input: [HermesSession],
                             query: String,
                             showCron: Bool,
                             showArchived: Bool = false) -> [HermesSession] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = input.filter { s in
            if !showArchived && (s.archived ?? false) { return false }
            if !showCron && s.isCron { return false }
            if s.isInternalChild == true { return false }
            if needle.isEmpty { return true }
            let haystack = [s.title ?? "", s.preview ?? "", s.id, s.model ?? ""].joined(separator: " ").lowercased()
            return haystack.contains(needle)
        }
        return filtered.sorted { a, b in
            let pa = a.pinned ?? false
            let pb = b.pinned ?? false
            if pa != pb { return pa && !pb }
            return a.activityTime > b.activityTime
        }
    }

    /// Deduplica preservando a ordem de chegada (paginas mais antigas entram antes).
    public static func mergeOlder(_ older: [HermesSession], into newer: [HermesSession]) -> [HermesSession] {
        var seen = Set(newer.map { $0.id })
        var out: [HermesSession] = []
        for s in older where !seen.contains(s.id) {
            seen.insert(s.id)
            out.append(s)
        }
        out.append(contentsOf: newer)
        return out
    }

    public static func mergeMessages(_ older: [HermesMessage], into newer: [HermesMessage]) -> [HermesMessage] {
        var seen = Set<Int>()
        var out: [HermesMessage] = []
        for m in older + newer {
            if let id = m.id {
                if seen.contains(id) { continue }
                seen.insert(id)
            }
            out.append(m)
        }
        return out
    }
}
