import Foundation

/// How much of the person's plan is used, as Claude Code reports it. Read when a phone asks, and never kept.
public struct Usage: Codable, Equatable, Sendable {
    public struct Fact: Codable, Equatable, Sendable { public var name: String, value: String }
    public struct Limit: Codable, Equatable, Sendable {
        public var name: String, percent: Double
        public var resetsAt: Double?
        public var level: String            // normal, high or full
    }
    public struct Share: Codable, Equatable, Sendable { public var name: String, detail: String, percent: Double }
    public struct Group: Codable, Equatable, Sendable { public var name: String, items: [Share] }
    /// What used the plan in the last day or week, on this Mac only.
    public struct Period: Codable, Equatable, Sendable { public var tips: [Share], groups: [Group] }

    public var account: [Fact] = []
    public var limits: [Limit] = []
    public var note: String?                // why there are no limits, in words for the person
    public var day: Period?, week: Period?

    init(_ reply: [String: Any], account who: [String: Any], now: Date = Date()) {
        account = [("Email", "email"), ("Organization", "organization"), ("Plan", "subscriptionType")].compactMap { name, key in
            (who[key] as? String).flatMap { $0.isEmpty ? nil : Fact(name: name, value: $0) }
        }
        let rates = reply["rate_limits"] as? [String: Any]
        let meter = rates?["meter"] as? [String: Any], high = Self.number(meter?["warning"]) ?? 75, full = Self.number(meter?["critical"]) ?? 90
        func add(_ name: String, _ percent: Any?, _ resets: Any?) {
            guard var percent = Self.number(percent) else { return }
            var date = (resets as? String).flatMap(Self.date)
            if let end = date, end <= now { percent = 0; date = nil }       // a new period has begun
            limits.append(Limit(name: name, percent: percent, resetsAt: date?.timeIntervalSince1970, level: percent >= full ? "full" : percent >= high ? "high" : "normal"))
        }
        if let list = rates?["limits"] as? [[String: Any]], !list.isEmpty {
            for row in list {
                let scope = row["scope"] as? [String: Any], model = (scope?["model"] as? [String: Any])?["display_name"] as? String
                let kind = row["kind"] as? String ?? ""
                add(kind == "session" ? "Session (5 hours)" : kind == "weekly_all" ? "Weekly (7 days)" : row["group"] as? String == "weekly" ? "Weekly \(model ?? "limit")" : model ?? Setup.readable(kind), row["percent"], row["resets_at"])
            }
        } else {
            for (name, key) in [("Session (5 hours)", "five_hour"), ("Weekly (7 days)", "seven_day"), ("Weekly Opus", "seven_day_opus"), ("Weekly Sonnet", "seven_day_sonnet")] {
                let row = rates?[key] as? [String: Any]
                add(name, row?["utilization"], row?["resets_at"])
            }
        }
        if let extra = rates?["extra_usage"] as? [String: Any], extra["is_enabled"] as? Bool == true { add("Usage credits", extra["utilization"], nil) }
        if limits.isEmpty { note = reply["rate_limits_available"] as? Bool == false ? "This Claude login has no plan limits to show." : "Claude couldn't load your limits. Try again in a moment." }
        let shares = reply["behaviors"] as? [String: Any]
        day = Self.period(shares?["day"]); week = Self.period(shares?["week"])
    }

    private static func period(_ value: Any?) -> Period? {
        guard let value = value as? [String: Any] else { return nil }
        var tips = (value["recommendations"] as? [[String: Any]] ?? []).compactMap { row in
            (row["title"] as? String).map { Share(name: $0, detail: row["detail"] as? String ?? "", percent: number(row["pct"]) ?? 0) }
        }
        if value["recommendations"] == nil {
            // Older versions give only the reason's key.
            let titles = ["long_context": "Start fresh when you switch tasks", "subagent_heavy": "Check which models your agents use", "cron": "Review sessions active over many hours",
                          "high_parallel": "Run fewer sessions at once", "always_on_context": "Turn off skills you don't use"]
            tips = (value["behaviors"] as? [[String: Any]] ?? []).compactMap { row in
                (row["key"] as? String).flatMap { titles[$0] }.map { Share(name: $0, detail: "", percent: number(row["pct"]) ?? 0) }
            }
        }
        let groups = [("Skills", "skills"), ("Agents", "agents"), ("Plugins", "plugins"), ("MCP servers", "mcp_servers")].compactMap { name, key -> Group? in
            let items = (value[key] as? [[String: Any]] ?? []).compactMap { row in
                (row["name"] as? String).map { Share(name: key == "skills" ? "/\($0)" : key == "agents" ? Setup.readable($0) : $0, detail: "", percent: number(row["pct"]) ?? 0) }
            }.sorted { $0.percent > $1.percent }.prefix(5)
            return items.isEmpty ? nil : Group(name: name, items: Array(items))
        }
        return Period(tips: tips, groups: groups)
    }

    private static func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }
    private static func date(_ text: String) -> Date? {
        let plain = ISO8601DateFormatter(), exact = ISO8601DateFormatter()
        exact.formatOptions.insert(.withFractionalSeconds)
        return plain.date(from: text) ?? exact.date(from: text)
    }
}
