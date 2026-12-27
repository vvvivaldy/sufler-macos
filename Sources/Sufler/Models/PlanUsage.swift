import Foundation

/// Only provider-reported limits. No estimates based on tokens or past sessions.
struct PlanUsage: Equatable {
    typealias Object = [String: Any]
    struct Window: Equatable {
        var label: String
        var percent: Double
        var reset: Date?
        var display: String {
            let number = percent > 0 && percent < 1 ? "<1" : String(Int((percent + 1e-8).rounded(.down)))
            return "\(label) · \(number)%"
        }
    }

    var windows = [Window]()
    var overage = false
    var depleted: Bool { windows.contains { $0.percent <= 0 } }
    var summary: String {
        windows.map(\.display).joined(separator: "     ")
    }

    mutating func add(_ label: String, _ percent: Double?, reset: Any? = nil) {
        guard let percent, (0...100).contains(percent) else { return }
        var when: Date?
        if let timestamp = reset as? Double { when = Date(timeIntervalSince1970: timestamp) }
        if let iso = reset as? String { when = ISO8601DateFormatter().date(from: iso) }
        windows.removeAll { $0.label == label }
        windows.append(Window(label: label, percent: percent, reset: when))
    }

    func check() throws {
        if depleted || overage {
            throw Issue(
                "Квота подписки закончилась или включён сверхлимитный расход. Проверьте лимиты в аккаунте сервиса.")
        }
    }

    static func codex(_ result: Object) -> Self {
        var usage = Self()
        guard let limits = result["rateLimits"] as? Object else { return usage }
        for key in ["primary", "secondary"] {
            guard let window = limits[key] as? Object, let used = window["usedPercent"] as? Double else { continue }
            let minutes = window["windowDurationMins"] as? Int ?? 0
            let label =
                switch minutes {
                case 10080: "Неделя"
                case 1440: "Сутки"
                case 0: key == "primary" ? "Основная" : "Дополнительная"
                default: minutes % 60 == 0 ? "\(minutes/60) ч" : "\(minutes) мин"
                }
            usage.add(label, max(0, 100 - used), reset: window["resetsAt"])
        }
        return usage
    }

    static func gemini(_ value: Object) throws -> Self {
        let result = value["result"] as? Object ?? value
        let command = result["command"] as? Object
        let data = command?["data"] as? Object
        var usage = Self()
        for group in data?["groups"] as? [Object] ?? [] {
            guard (group["name"] as? String)?.lowercased().contains("gemini") == true else { continue }
            for item in group["buckets"] as? [Object] ?? [] where item["disabled"] as? Bool != true {
                guard let window = item["window"] as? String else { continue }
                let label = window == "weekly" ? "Неделя" : window == "5h" ? "5 ч" : "Лимит"
                let remaining = item["remaining_fraction"] as? Double ?? item["remainingFraction"] as? Double
                usage.add(label, (remaining ?? 0) * 100, reset: item["reset_time"] ?? item["resetTime"])
            }
        }
        if usage.windows.isEmpty, let rows = result["response"] as? String {
            for row in rows.components(separatedBy: .newlines) {
                let cols = row.components(separatedBy: "\t")
                guard cols.count >= 3, cols[0].lowercased().contains("gemini"), cols[2].hasSuffix("%") else { continue }
                usage.add(
                    cols[1].lowercased().contains("weekly") ? "Неделя" : "5 ч", Double(cols[2].dropLast()),
                    reset: cols.count > 3 ? cols[3] : nil)
            }
        }
        guard !usage.windows.isEmpty, result["status"] as? String != "ERROR" else {
            throw Issue("Не удалось подтвердить квоту Gemini. Проверьте доступ и лимиты в аккаунте Google.")
        }
        return usage
    }

    static func copilot(_ result: Object) -> Self {
        var usage = Self()
        let snapshots = result["quotaSnapshots"] as? [String: Object] ?? [:]
        for (key, item) in snapshots.sorted(by: { $0.key < $1.key }) {
            let label: String
            switch key.lowercased().replacingOccurrences(of: "_", with: "") {
            case "premiuminteractions", "premiumrequests": label = "Премиум"
            case "chat": label = "Чат"
            case "aicredits", "credits": label = "Кредиты"
            default: continue
            }
            guard item["isUnlimitedEntitlement"] as? Bool != true else { continue }
            usage.add(label, item["remainingPercentage"] as? Double, reset: item["resetDate"])
        }
        return usage
    }

    mutating func claude(_ info: Object) {
        let period = info["rateLimitType"] as? String
        let label = period == "five_hour" ? "5 ч" : period == "seven_day" ? "Неделя" : "Лимит"
        if let used = info["utilization"] as? Double { add(label, max(0, 100 - used * 100), reset: info["resetsAt"]) }
        if info["isUsingOverage"] as? Bool == true || info["status"] as? String == "rejected" { overage = true }
    }
}
