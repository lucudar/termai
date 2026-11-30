import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Which failed requests are worth sending again: rate limits, overloaded gateways and dropped connections.
public enum Retry {
    /// Seconds to wait before each new attempt.
    public static let defaultDelays: [Double] = [1, 3, 8, 15]

    static let statuses: Set<Int> = [408, 425, 429, 500, 502, 503, 504, 520, 522, 524, 529]

    static let networkCodes: [URLError.Code] = [
        .timedOut, .networkConnectionLost, .notConnectedToInternet, .cannotConnectToHost, .cannotFindHost,
        .dnsLookupFailed,
    ]

    public static func isTransient(_ error: Error) -> Bool {
        if let api = error as? APIError { return statuses.contains(api.status) }
        if let stream = error as? StreamError {
            if stream == .incomplete { return true }
            let message = stream.message.lowercased()
            return message.contains("overloaded") || message.contains("rate_limit") || message.contains("rate limit")
        }
        if let url = error as? URLError { return networkCodes.contains(url.code) }
        let ns = error as NSError
        return ns.domain == NSURLErrorDomain && networkCodes.contains { $0.rawValue == ns.code }
    }

    /// A 400 from a gateway that does not take `cache_control`; the request goes again without it.
    public static func rejectsCaching(_ error: Error) -> Bool {
        guard let api = error as? APIError, api.status == 400 else { return false }
        let message = api.message.lowercased()
        return message.contains("cache_control") || message.contains("cache control")
    }

    /// A short reason for the transcript: `rate limited`, `overloaded`, `HTTP 502`.
    public static func reason(_ error: Error) -> String {
        if let api = error as? APIError {
            switch api.status {
            case 429: return "rate limited"
            case 503, 529: return "overloaded"
            default: return "HTTP \(api.status)"
            }
        }
        if let stream = error as? StreamError { return stream == .incomplete ? "connection problem" : "the gateway is busy" }
        return "connection problem"
    }
}
