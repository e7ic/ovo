import Foundation

/// Answers DNS questions about `.test` names with this Mac's loopback address.
/// It never forwards a question and refuses every other name.
public enum LocalDNSResponder {
    private static let headerLength = 12
    private static let timeToLive: UInt32 = 60
    private static let typeA: UInt16 = 1
    private static let typeAny: UInt16 = 255
    private static let classInternet: UInt16 = 1

    private enum ResponseCode: UInt8 {
        case success = 0
        case formatError = 1
        case notImplemented = 4
        case refused = 5
    }

    /// Returns nil for datagrams that must not be answered, such as responses.
    public static func response(to query: Data) -> Data? {
        let bytes = [UInt8](query)
        guard bytes.count >= headerLength, bytes[2] & 0x80 == 0 else { return nil }
        guard (bytes[2] >> 3) & 0x0F == 0 else { return reply(to: bytes, code: .notImplemented) }
        guard bytes[4] == 0, bytes[5] == 1, let question = question(in: bytes) else {
            return reply(to: bytes, code: .formatError)
        }
        guard question.labels.last == "test", question.recordClass == classInternet else {
            return reply(to: bytes, code: .refused, questionEnd: question.end)
        }
        // Other record types exist but are empty. OVO listens on IPv4 only, so an
        // AAAA answer would send browsers to an address nobody serves.
        let hasAddress = question.type == typeA || question.type == typeAny
        return reply(to: bytes, code: .success, questionEnd: question.end, includesAddress: hasAddress)
    }

    private struct Question {
        let labels: [String]
        let type: UInt16
        let recordClass: UInt16
        let end: Int
    }

    private static func question(in bytes: [UInt8]) -> Question? {
        var labels: [String] = []
        var index = headerLength
        while true {
            guard index < bytes.count else { return nil }
            let length = Int(bytes[index])
            index += 1
            if length == 0 { break }
            // A question has nothing earlier to point at, so compression is invalid.
            guard length <= 63, index + length <= bytes.count, index + length - headerLength <= 254 else { return nil }
            labels.append(String(decoding: bytes[index..<(index + length)], as: UTF8.self).lowercased())
            index += length
        }
        guard index + 4 <= bytes.count else { return nil }
        return Question(
            labels: labels,
            type: UInt16(bytes[index]) << 8 | UInt16(bytes[index + 1]),
            recordClass: UInt16(bytes[index + 2]) << 8 | UInt16(bytes[index + 3]),
            end: index + 4
        )
    }

    private static func reply(
        to query: [UInt8],
        code: ResponseCode,
        questionEnd: Int? = nil,
        includesAddress: Bool = false
    ) -> Data {
        var response: [UInt8] = [query[0], query[1]]
        // Response, authoritative; opcode and "recursion desired" are echoed.
        response.append(0x84 | (query[2] & 0x79))
        response.append(code.rawValue)
        response += [0, questionEnd == nil ? 0 : 1, 0, includesAddress ? 1 : 0, 0, 0, 0, 0]
        if let questionEnd { response += query[headerLength..<questionEnd] }
        if includesAddress {
            response += [0xC0, UInt8(headerLength), 0, 1, 0, 1]
            response += withUnsafeBytes(of: timeToLive.bigEndian, Array.init)
            response += [0, 4, 127, 0, 0, 1]
        }
        return Data(response)
    }
}
