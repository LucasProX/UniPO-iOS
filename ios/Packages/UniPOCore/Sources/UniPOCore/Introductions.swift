import Foundation

/// Short-lived, single-scan codes are accepted by the scanner only.
public struct StudentIntroduction: Decodable, Sendable {
    public let code, expiresAt:String
    public let lifetimeSeconds:Int

    public static func read(_ raw:String,space:String) -> String? {
        guard space.utf8.count == 16, space.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        let prefix = "unipo://meet/\(space)/"
        guard raw.utf8.count == prefix.utf8.count + 32, raw.hasPrefix(prefix) else { return nil }
        let pass = String(raw.dropFirst(prefix.count))
        guard pass.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) ||
                                     (97...122).contains($0) || $0 == 95 || $0 == 45 }) else { return nil }
        return pass
    }
    public func display(space:String) -> String? {
        let raw = "unipo://meet/\(space)/\(code)"
        guard (1...300).contains(lifetimeSeconds), Self.read(raw,space:space) == code else { return nil }
        return raw
    }
}

public extension APIClient {
    func issueIntroduction() async throws -> StudentIntroduction {
        try await request(path:"social/introductions",method:"POST")
    }
    func withdrawIntroduction(_ pass:StudentIntroduction) async throws {
        let _:Bool = try await request(path:"social/introductions/revoke",method:"POST",body:["code":pass.code])
    }
    func readIntroduction(_ raw:String,space:String) async throws -> StudentPlate {
        struct Reply: Decodable { let card:StudentPlate }
        guard let code = StudentIntroduction.read(raw,space:space) else { throw APIError.invalidURL }
        let response:Reply = try await request(path:"social/introductions/resolve",method:"POST",body:["code":code])
        return response.card
    }
}
