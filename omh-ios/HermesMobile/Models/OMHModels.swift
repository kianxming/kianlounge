import Foundation

struct OMHRuns: Decodable {
    let runs: [OMHRun]
    let truncated: Bool
    let schemaVersion: String?

    var sections: (inProgress: [OMHRun], recent: [OMHRun]) {
        let newestFirst = runs.sorted { ($0.updated ?? -.infinity) > ($1.updated ?? -.infinity) }
        return (newestFirst.filter(\.isInProgress), newestFirst.filter { !$0.isInProgress })
    }

    private enum CodingKeys: String, CodingKey { case runs, truncated, schemaVersion }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard let rows: [OMHRun] = container.decodeRowsIfPresent(forKey: .runs) else {
            throw DecodingError.dataCorruptedError(forKey: .runs, in: container, debugDescription: "Expected runs array")
        }
        runs = rows
        truncated = try container.decodeIfPresent(Bool.self, forKey: .truncated) ?? false
        schemaVersion = try container.decodeIfPresent(String.self, forKey: .schemaVersion)
    }
}

struct OMHRun: Decodable, Identifiable {
    struct ID: Hashable {
        let key: String
        let run: String
    }

    struct Counts: Decodable {
        let total: Int
        let done: Int
        let running: Int?
        let out: Int?
        let failed: Int?
        let parked: Int?
        let waiting: Int?
    }

    struct Criterion: Decodable, Identifiable {
        let id: String
        let text: String
        let verdict: String?
        let evidence: String?
    }

    let key: String
    let run: String
    let title: String?
    let goal: String?
    let state: String
    let counts: Counts?
    let started: TimeInterval?
    let updated: TimeInterval?
    let ended: TimeInterval?
    let session: String?
    let verdict: String?
    let criteria: [Criterion]
    let verdictReasons: [String]

    var id: ID { ID(key: key, run: run) }
    var isInProgress: Bool { state == "running" || state == "paused" || state == "needs_repair" }

    private enum CodingKeys: String, CodingKey {
        case key, run, title, goal, state, counts, started, updated, ended, session, verdict, criteria, verdictReasons
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        key = try container.decode(String.self, forKey: .key)
        run = try container.decode(String.self, forKey: .run)
        guard !key.isEmpty, !run.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .run, in: container, debugDescription: "Empty run identity")
        }
        title = try container.decodeIfPresent(String.self, forKey: .title)
        goal = try container.decodeIfPresent(String.self, forKey: .goal)
        state = try container.decode(String.self, forKey: .state)
        counts = try container.decodeIfPresent(Counts.self, forKey: .counts)
        started = try container.decodeIfPresent(TimeInterval.self, forKey: .started)
        updated = try container.decodeIfPresent(TimeInterval.self, forKey: .updated)
        ended = try container.decodeIfPresent(TimeInterval.self, forKey: .ended)
        session = try container.decodeIfPresent(String.self, forKey: .session)
        verdict = try container.decodeIfPresent(String.self, forKey: .verdict)
        criteria = container.decodeRowsIfPresent(forKey: .criteria) ?? []
        verdictReasons = container.decodeRowsIfPresent(forKey: .verdictReasons) ?? []
    }
}

struct OMHRunDetail: Decodable {
    let run: OMHRun
    let nodes: [OMHNode]

    private enum CodingKeys: String, CodingKey { case run, nodes }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        run = try container.decode(OMHRun.self, forKey: .run)
        nodes = container.decodeRowsIfPresent(forKey: .nodes) ?? []
    }
}

struct OMHNode: Decodable, Identifiable {
    struct Attempt: Decodable {
        let n: Int
        let state: String
        let started: TimeInterval?
        let ended: TimeInterval?
        let summary: String?
        let workspace: String?
        let parked: Parked?
    }

    struct Handoff: Decodable {
        let present: Bool
        let text: String?
        let truncated: Bool?
    }

    struct Link: Decodable {
        let url: String
        let kind: String
    }

    struct Parked: Decodable {
        let handle: String?
        let wakeAt: TimeInterval?
        let wakeAsked: JSONValue?
        let parksLeft: Int?
    }

    let id: String
    let label: String?
    let deps: [String]
    let layer: Int?
    let state: String
    let role: String?
    let origin: String?
    let category: String?
    let model: String?
    let provider: String?
    let route: String?
    let routeWhy: String?
    let childSession: String?
    let attempts: [Attempt]
    let handoff: Handoff?
    let links: [Link]
    let parked: Parked?

    private enum CodingKeys: String, CodingKey {
        case id, label, deps, layer, state, role, origin, category, model, provider, route, routeWhy, childSession
        case attempts, handoff, links, parked
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        guard !id.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .id, in: container, debugDescription: "Empty node identity")
        }
        label = try container.decodeIfPresent(String.self, forKey: .label)
        deps = container.decodeRowsIfPresent(forKey: .deps) ?? []
        layer = try container.decodeIfPresent(Int.self, forKey: .layer)
        state = try container.decode(String.self, forKey: .state)
        role = try container.decodeIfPresent(String.self, forKey: .role)
        origin = try container.decodeIfPresent(String.self, forKey: .origin)
        category = try container.decodeIfPresent(String.self, forKey: .category)
        model = try container.decodeIfPresent(String.self, forKey: .model)
        provider = try container.decodeIfPresent(String.self, forKey: .provider)
        route = try container.decodeIfPresent(String.self, forKey: .route)
        routeWhy = try container.decodeIfPresent(String.self, forKey: .routeWhy)
        childSession = try container.decodeIfPresent(String.self, forKey: .childSession)
        attempts = container.decodeRowsIfPresent(forKey: .attempts) ?? []
        handoff = try container.decodeIfPresent(Handoff.self, forKey: .handoff)
        links = container.decodeRowsIfPresent(forKey: .links) ?? []
        parked = try container.decodeIfPresent(Parked.self, forKey: .parked)
    }
}

struct OMHHUD: Decodable {
    struct DAGRun: Decodable {
        let run: String
        let name: String?
        let nodes: Int?
        let state: String
        let updatedAt: TimeInterval?
    }

    let todo: OMHPlan?
    let dagRuns: [DAGRun]
    let version: String?

    private enum CodingKeys: String, CodingKey { case todo, dagRuns, version }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        todo = try? container.decodeIfPresent(OMHPlan.self, forKey: .todo)
        dagRuns = container.decodeRowsIfPresent(forKey: .dagRuns) ?? []
        version = try container.decodeIfPresent(String.self, forKey: .version)
    }
}

struct OMHPlan: Decodable {
    struct Counts: Decodable {
        let total: Int
        let done: Int
        let active: Int?
        let pending: Int?
    }

    struct Item: Decodable {
        let text: String
        let state: String
        let phase: String?
        let depth: Int?
        let blockedReason: String?
    }

    let status: String
    let title: String?
    let ownRecord: Bool
    let counts: Counts?
    let items: [Item]

    var shouldShow: Bool { ownRecord && status != "absent" && !items.isEmpty }

    private enum CodingKeys: String, CodingKey { case status, title, ownRecord, counts, items }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        status = try container.decode(String.self, forKey: .status)
        title = try container.decodeIfPresent(String.self, forKey: .title)
        ownRecord = try container.decodeIfPresent(Bool.self, forKey: .ownRecord) ?? false
        counts = try container.decodeIfPresent(Counts.self, forKey: .counts)
        items = container.decodeRowsIfPresent(forKey: .items) ?? []
    }
}

enum OMHFollowUp {
    static func continueRun(_ run: String) -> String {
        "/dag-ulw Continue run \(run). First check omh_dag action=status run=\(run). Keep its goal, scopes and restrictions, and do not redefine the run."
    }

    static func retryStep(_ node: String, in run: String) -> String {
        "/dag-ulw Retry \(node) in \(run). First check omh_dag action=status run=\(run). If that node is still an open failure, use omh_dag action=repair with one new repair node and a changed strategy inside the original scope. Do not redefine the run or retry unrelated steps."
    }
}
