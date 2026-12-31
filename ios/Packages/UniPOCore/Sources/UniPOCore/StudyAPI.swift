import Foundation

private let studyPath = "pathways/journey"

private func validStep(_ value: String) throws -> String {
    guard value.range(of: #"^[a-z]{1,36}-[1-8]$"#, options: .regularExpression) != nil else { throw APIError.invalidURL }
    return value
}

private func recordPath(_ step: String, _ day: String) throws -> String {
    guard StudyClock.date(day) != nil else { throw APIError.invalidURL }
    return try studyPath + "/records/" + validStep(step) + "/" + day
}

public extension APIClient {
    func studyCatalog() async throws -> StudyCatalog {
        try await request(path: studyPath + "/catalog")
    }

    func studyWorkspace() async throws -> StudyWorkspace {
        try await request(path: studyPath)
    }

    func updateStudyPreferences(_ value: StudyPreferences) async throws -> StudyPreferences {
        var body: [String: Any] = ["weeklyMinutes": value.weeklyMinutes, "timeBand": value.timeBand.rawValue,
                                   "version": value.version, "weekdayMask": value.weekdayMask]
        body["focus"] = value.focus
        return try await request(path: studyPath + "/preferences", method: "PUT", body: body)
    }

    func updateStudy(step: StudyStep, previous: StudyProgress?, state: StudyState, intention: String? = nil,
                     outcome: String? = nil, at: Date? = nil, duration: Int? = nil, lead: Int? = nil) async throws -> StudyProgress {
        guard previous == nil || previous?.id == step.id else { throw APIError.invalidURL }
        var body: [String: Any] = ["state": state.rawValue, "version": previous?.version ?? 0,
                                   "durationMinutes": duration ?? previous?.durationMinutes ?? step.minutes]
        if state != .none {
            body["intention"] = intention ?? previous?.intention
            body["outcome"] = outcome ?? previous?.outcome
        }
        if state == .active, let at {
            body["startsAt"] = ISO8601DateFormatter().string(from: at)
            body["remindBefore"] = lead
        }
        return try await request(path: studyPath + "/steps/" + validStep(step.id), method: "PUT", body: body)
    }

    func studyRecords(step: String? = nil, cursor: String? = nil) async throws -> StudyPage {
        var query = [URLQueryItem]()
        if let step { query.append(URLQueryItem(name: "step", value: try validStep(step))) }
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        return try await request(path: studyPath + "/records", query: query)
    }

    func studyRecord(_ step: String, day: String) async throws -> StudyRecord {
        try await request(path: recordPath(step, day))
    }

    func updateStudyRecord(_ row: StudyRecord, minutes: Int, note: String) async throws -> StudyRecord {
        try await request(path: recordPath(row.step, row.day), method: "PUT",
                          body: ["version": row.version, "minutes": minutes, "note": note])
    }

    func removeStudyRecord(_ row: StudyRecord) async throws -> Bool {
        try await request(path: recordPath(row.step, row.day), method: "DELETE",
                          query: [URLQueryItem(name: "version", value: String(row.version))])
    }
}
