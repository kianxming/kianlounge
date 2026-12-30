import Foundation

enum HermesOMHError: Error, Equatable {
    case tooOld
    case notInstalled
    case notFound
    case mismatchedRun
    case server(String)
}

@MainActor struct HermesOMHClient {
    let http: HermesConnection
    let profile: String

    private func answer(_ rest: HermesREST) async throws -> (body: Data, status: Int) {
        try Task.checkCancellation()
        return try await http.answer(rest, validateDispatch: { try Task.checkCancellation() })
    }

    func runs(limit: Int, session: String? = nil) async throws -> OMHRuns {
        let reply = try await answer(.omhRuns(limit: limit, session: session, profile: profile))
        if reply.status == 404 {
            let probe = try await answer(.omhHUD(session: session, profile: profile))
            if probe.status == 404 { throw HermesOMHError.notInstalled }
            _ = try checked(probe)
            throw HermesOMHError.tooOld
        }
        return try JSONDecoder.snakeCase.decode(OMHRuns.self, from: checked(reply))
    }

    func run(key: String, run: String) async throws -> OMHRunDetail {
        let reply = try await answer(.omhRun(key: key, run: run, profile: profile))
        let detail = try JSONDecoder.snakeCase.decode(OMHRunDetail.self, from: checked(reply))
        guard detail.run.key == key, detail.run.run == run else { throw HermesOMHError.mismatchedRun }
        return detail
    }

    func hud(session: String? = nil) async throws -> OMHHUD {
        let reply = try await answer(.omhHUD(session: session, profile: profile))
        return try JSONDecoder.snakeCase.decode(OMHHUD.self, from: checked(reply))
    }

    private struct ErrorBody: Decodable {
        let error: String?
    }

    private func checked(_ reply: (body: Data, status: Int)) throws -> Data {
        if reply.status == 404 { throw HermesOMHError.notFound }
        let data = try HermesConnection.accepted(reply)
        guard reply.status == 200 else { throw BotFailure.rejected(reply.status) }
        if let error = try HermesConnection.decode(ErrorBody.self, data).error, !error.isEmpty {
            throw HermesOMHError.server(error)
        }
        return data
    }
}
