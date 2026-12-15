import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum RetryPolicy {
    /// Espera entre tentativas (segundos) para falhas transitorias.
    public static let delaysSeconds: [Double] = [1.5, 4.0]

    public static func isTransientStatus(_ code: Int) -> Bool {
        code == 408 || code == 429 || (500...504).contains(code)
    }

    public static func isTransient(_ error: Error) -> Bool {
        guard let urlError = error as? URLError else { return false }
        switch urlError.code {
        case .timedOut, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost,
             .dnsLookupFailed, .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff,
             .badServerResponse, .resourceUnavailable:
            return true
        default:
            return false
        }
    }
}
