import Foundation

public enum HermesFormat {
    public static func relativeTime(_ epoch: Double?, now: Double = Date().timeIntervalSince1970) -> String {
        guard let epoch, epoch > 0 else { return "" }
        let delta = max(0, now - epoch)
        if delta < 60 { return "agora" }
        if delta < 3600 { return "\(Int(delta / 60)) min" }
        if delta < 86400 { return "\(Int(delta / 3600)) h" }
        if delta < 86400 * 30 { return "\(Int(delta / 86400)) d" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "pt_BR")
        formatter.dateFormat = "dd/MM/yy"
        return formatter.string(from: Date(timeIntervalSince1970: epoch))
    }

    public static func compactCount(_ n: Int?) -> String {
        guard let n else { return "0" }
        if n >= 1_000_000 { return String(format: "%.1fM", Double(n) / 1_000_000) }
        if n >= 1_000 { return String(format: "%.1fk", Double(n) / 1_000) }
        return "\(n)"
    }

    public static func cost(_ value: Double?) -> String {
        guard let value, value > 0 else { return "" }
        return String(format: "$%.4f", value)
    }

    /// Humanos para os codigos de escolha da aprovacao.
    public static func approvalLabel(_ choice: String) -> String {
        switch choice {
        case "once": return "Aprovar"
        case "session": return "Nesta sessão"
        case "always": return "Sempre"
        case "deny": return "Negar"
        default: return choice
        }
    }

    public static func isDeny(_ choice: String) -> Bool {
        choice == "deny"
    }
}
