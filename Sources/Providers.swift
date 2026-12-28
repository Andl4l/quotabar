import Foundation

enum Providers {
    private static let httpTimeout: TimeInterval = 15.0

    // MARK: - Antigravity (Official `agy usage --json`)

    private struct AgyUsageEnvelope: Decodable {
        let command: CommandPayload?
        struct CommandPayload: Decodable { let data: UsageData? }
        struct UsageData: Decodable { let groups: [GroupDTO]? }
        struct GroupDTO: Decodable {
            let name: String
            let buckets: [BucketDTO]?
        }
        struct BucketDTO: Decodable {
            let id: String
            let name: String
            let window: String?
            let remaining_fraction: Double
            let reset_time: String?
        }
    }

    static func findAgyBinary() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(home)/.local/bin/agy",
            "\(home)/.antigravity/bin/agy",
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy",
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                let candidate = "\(dir)/agy"
                if FileManager.default.isExecutableFile(atPath: candidate) {
                    return candidate
                }
            }
        }
        return nil
    }

    static func fetchAntigravity() -> ProviderSection {
        guard let agyPath = findAgyBinary() else {
            return ProviderSection(
                id: "antigravity",
                name: "Antigravity",
                symbol: "sparkles",
                metrics: [],
                error: "Official agy CLI not found (~/.local/bin/agy)",
                needsLogin: false
            )
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: agyPath)
        proc.arguments = ["usage", "--json"]

        var env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        env["HOME"] = home
        env["PATH"] = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:\(env["PATH"] ?? "")"
        proc.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        do {
            try proc.run()
        } catch {
            return ProviderSection(
                id: "antigravity",
                name: "Antigravity",
                symbol: "sparkles",
                metrics: [],
                error: "Failed to run agy: \(error.localizedDescription)",
                needsLogin: false
            )
        }

        let sem = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in sem.signal() }
        if sem.wait(timeout: .now() + 18.0) == .timedOut {
            proc.terminate()
            return ProviderSection(
                id: "antigravity",
                name: "Antigravity",
                symbol: "sparkles",
                metrics: [],
                error: "Request timed out (18s)",
                needsLogin: false
            )
        }

        let outStr = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let errStr = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        let combined = (outStr + " " + errStr).lowercased()
        if combined.contains("not signed in") || combined.contains("sign in") || combined.contains("unauthenticated") || combined.contains("agy login") {
            return ProviderSection(
                id: "antigravity",
                name: "Antigravity",
                symbol: "sparkles",
                metrics: [],
                error: "Sign in once via the official agy CLI.",
                needsLogin: true
            )
        }

        guard proc.terminationStatus == 0,
              let start = outStr.firstIndex(of: "{"),
              let data = String(outStr[start...]).data(using: .utf8),
              let decoded = try? JSONDecoder().decode(AgyUsageEnvelope.self, from: data),
              let groups = decoded.command?.data?.groups else {
            let msg = errStr.isEmpty ? "Could not parse agy usage" : String(errStr.prefix(120))
            return ProviderSection(
                id: "antigravity",
                name: "Antigravity",
                symbol: "sparkles",
                metrics: [],
                error: msg,
                needsLogin: false
            )
        }

        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoPlain = ISO8601DateFormatter()
        isoPlain.formatOptions = [.withInternetDateTime]

        var metrics: [QuotaMetric] = []
        for g in groups {
            guard let rawBuckets = g.buckets, !rawBuckets.isEmpty else { continue }
            let shortGroup = g.name
                .replacingOccurrences(of: " Models", with: "")
                .replacingOccurrences(of: " models", with: "")
                .replacingOccurrences(of: " and ", with: "/")
            let sorted = rawBuckets.sorted { a, b in
                let rank: (AgyUsageEnvelope.BucketDTO) -> Int = {
                    let w = ($0.window ?? "").lowercased()
                    return (w == "5h" || $0.id.contains("5h")) ? 0 : ((w == "weekly" || $0.id.contains("weekly")) ? 1 : 2)
                }
                return rank(a) < rank(b)
            }
            for b in sorted {
                let frac = max(0.0, min(1.0, b.remaining_fraction))
                let pct = Int((frac * 100.0).rounded())
                let win = (b.window ?? "").lowercased()
                let winLabel = (win == "5h" || b.id.contains("5h")) ? "5-Hour" : ((win == "weekly" || b.id.contains("weekly")) ? "Weekly" : b.name)
                let resetDate: Date? = b.reset_time.flatMap { $0.isEmpty ? nil : (isoFrac.date(from: $0) ?? isoPlain.date(from: $0)) }
                metrics.append(QuotaMetric(
                    id: "agy-\(b.id)",
                    label: "\(shortGroup) · \(winLabel)",
                    percent: pct,
                    fraction: frac,
                    primaryValue: "\(pct)%",
                    subtitle: formatResetCountdown(resetDate),
                    isWarning: pct < 20
                ))
            }
        }

        return ProviderSection(
            id: "antigravity",
            name: "Antigravity",
            symbol: "sparkles",
            metrics: metrics,
            error: nil,
            needsLogin: false
        )
    }

    // MARK: - HTTP Helper

    private struct SimpleError: Error {
        let message: String
    }

    private static func performJSONRequest(url: URL, headers: [String: String]) -> Result<[String: Any], SimpleError> {
        var req = URLRequest(url: url)
        req.timeoutInterval = httpTimeout
        for (k, v) in headers {
            req.setValue(v, forHTTPHeaderField: k)
        }

        let sem = DispatchSemaphore(value: 0)
        var out: Result<[String: Any], SimpleError> = .failure(SimpleError(message: "No response"))

        let task = URLSession.shared.dataTask(with: req) { data, resp, err in
            defer { sem.signal() }
            if let err = err {
                out = .failure(SimpleError(message: err.localizedDescription))
                return
            }
            guard let http = resp as? HTTPURLResponse, let data = data else {
                out = .failure(SimpleError(message: "Invalid response"))
                return
            }
            guard (200...299).contains(http.statusCode) else {
                out = .failure(SimpleError(message: "HTTP \(http.statusCode)"))
                return
            }
            guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                out = .failure(SimpleError(message: "Invalid JSON"))
                return
            }
            out = .success(obj)
        }
        task.resume()
        if sem.wait(timeout: .now() + httpTimeout + 2) == .timedOut {
            task.cancel()
            return .failure(SimpleError(message: "Timed out"))
        }
        return out
    }

    private static func monthStartDate() -> Date {
        let cal = Calendar(identifier: .gregorian)
        var comps = cal.dateComponents(in: TimeZone(secondsFromGMT: 0)!, from: Date())
        comps.day = 1
        comps.hour = 0
        comps.minute = 0
        comps.second = 0
        return cal.date(from: comps) ?? Date()
    }

    // MARK: - OpenRouter

    static func fetchOpenRouter(apiKey: String) -> ProviderSection {
        guard let url = URL(string: "https://openrouter.ai/api/v1/auth/key") else {
            return ProviderSection(id: "openrouter", name: "OpenRouter", symbol: "arrow.triangle.branch", metrics: [], error: "Bad URL", needsLogin: false)
        }
        switch performJSONRequest(url: url, headers: ["Authorization": "Bearer \(apiKey)"]) {
        case .failure(let err):
            return ProviderSection(id: "openrouter", name: "OpenRouter", symbol: "arrow.triangle.branch", metrics: [], error: err.message, needsLogin: false)
        case .success(let root):
            guard let data = root["data"] as? [String: Any] else {
                return ProviderSection(id: "openrouter", name: "OpenRouter", symbol: "arrow.triangle.branch", metrics: [], error: "Unexpected response", needsLogin: false)
            }
            let usage = (data["usage"] as? Double) ?? 0.0
            let limitVal = data["limit"] as? Double
            let remainingVal = data["limit_remaining"] as? Double

            if let limitVal = limitVal, limitVal > 0 {
                let rem: Double = remainingVal ?? max(0.0, limitVal - usage)
                let frac: Double = max(0.0, min(1.0, rem / limitVal))
                let pct = Int((frac * 100.0).rounded())
                let metric = QuotaMetric(
                    id: "or-credit",
                    label: "Credit Remaining",
                    percent: pct,
                    fraction: frac,
                    primaryValue: "\(formatCurrency(rem)) / \(formatCurrency(limitVal))",
                    subtitle: "used \(formatCurrency(usage))",
                    isWarning: pct < 20
                )
                return ProviderSection(id: "openrouter", name: "OpenRouter", symbol: "arrow.triangle.branch", metrics: [metric], error: nil, needsLogin: false)
            } else {
                let metric = QuotaMetric(
                    id: "or-usage",
                    label: "Total Spend",
                    percent: nil,
                    fraction: nil,
                    primaryValue: formatCurrency(usage),
                    subtitle: "no key limit set",
                    isWarning: false
                )
                return ProviderSection(id: "openrouter", name: "OpenRouter", symbol: "arrow.triangle.branch", metrics: [metric], error: nil, needsLogin: false)
            }
        }
    }

    // MARK: - OpenAI Organization Costs

    static func fetchOpenAI(adminKey: String, monthlyBudget: Double) -> ProviderSection {
        let startUnix = Int(monthStartDate().timeIntervalSince1970)
        guard let url = URL(string: "https://api.openai.com/v1/organization/costs?start_time=\(startUnix)&bucket_width=1d&limit=31") else {
            return ProviderSection(id: "openai", name: "OpenAI API", symbol: "cpu", metrics: [], error: "Bad URL", needsLogin: false)
        }
        switch performJSONRequest(url: url, headers: ["Authorization": "Bearer \(adminKey)"]) {
        case .failure(let err):
            return ProviderSection(id: "openai", name: "OpenAI API", symbol: "cpu", metrics: [], error: err.message == "HTTP 403" ? "Requires Admin API key" : err.message, needsLogin: false)
        case .success(let root):
            var total = 0.0
            if let buckets = root["data"] as? [[String: Any]] {
                for b in buckets {
                    if let results = b["results"] as? [[String: Any]] {
                        for r in results {
                            if let amount = r["amount"] as? [String: Any], let val = amount["value"] as? Double {
                                total += val
                            }
                        }
                    }
                }
            }
            let budget = max(0.01, monthlyBudget)
            let rem = max(0.0, budget - total)
            let frac = max(0.0, min(1.0, rem / budget))
            let pct = Int((frac * 100.0).rounded())
            let metric = QuotaMetric(
                id: "openai-mtd",
                label: "Month Budget Left",
                percent: pct,
                fraction: frac,
                primaryValue: "\(formatCurrency(total)) / \(formatCurrency(budget))",
                subtitle: "\(formatCurrency(rem)) left",
                isWarning: pct < 20
            )
            return ProviderSection(id: "openai", name: "OpenAI API", symbol: "cpu", metrics: [metric], error: nil, needsLogin: false)
        }
    }

    // MARK: - Anthropic Organization Cost Report

    static func fetchAnthropic(adminKey: String, monthlyBudget: Double) -> ProviderSection {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        let startISO = iso.string(from: monthStartDate())
        guard let encoded = startISO.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://api.anthropic.com/v1/organizations/cost_report?starting_at=\(encoded)&bucket_width=1d&limit=31") else {
            return ProviderSection(id: "anthropic", name: "Anthropic API", symbol: "brain.head.profile", metrics: [], error: "Bad URL", needsLogin: false)
        }
        let headers = [
            "x-api-key": adminKey,
            "anthropic-version": "2023-06-01",
        ]
        switch performJSONRequest(url: url, headers: headers) {
        case .failure(let err):
            return ProviderSection(id: "anthropic", name: "Anthropic API", symbol: "brain.head.profile", metrics: [], error: err.message == "HTTP 403" ? "Requires Admin API key" : err.message, needsLogin: false)
        case .success(let root):
            var totalCents = 0.0
            if let buckets = root["data"] as? [[String: Any]] {
                for b in buckets {
                    if let results = b["results"] as? [[String: Any]] {
                        for r in results {
                            if let str = r["amount"] as? String, let val = Double(str) {
                                totalCents += val
                            } else if let val = r["amount"] as? Double {
                                totalCents += val
                            }
                        }
                    }
                }
            }
            let totalUSD = totalCents / 100.0
            let budget = max(0.01, monthlyBudget)
            let rem = max(0.0, budget - totalUSD)
            let frac = max(0.0, min(1.0, rem / budget))
            let pct = Int((frac * 100.0).rounded())
            let metric = QuotaMetric(
                id: "anthropic-mtd",
                label: "Month Budget Left",
                percent: pct,
                fraction: frac,
                primaryValue: "\(formatCurrency(totalUSD)) / \(formatCurrency(budget))",
                subtitle: "\(formatCurrency(rem)) left",
                isWarning: pct < 20
            )
            return ProviderSection(id: "anthropic", name: "Anthropic API", symbol: "brain.head.profile", metrics: [metric], error: nil, needsLogin: false)
        }
    }

    // MARK: - DeepSeek Balance

    static func fetchDeepSeek(apiKey: String) -> ProviderSection {
        guard let url = URL(string: "https://api.deepseek.com/user/balance") else {
            return ProviderSection(id: "deepseek", name: "DeepSeek", symbol: "waveform.path.ecg", metrics: [], error: "Bad URL", needsLogin: false)
        }
        switch performJSONRequest(url: url, headers: ["Authorization": "Bearer \(apiKey)"]) {
        case .failure(let err):
            return ProviderSection(id: "deepseek", name: "DeepSeek", symbol: "waveform.path.ecg", metrics: [], error: err.message, needsLogin: false)
        case .success(let root):
            guard let infos = root["balance_infos"] as? [[String: Any]], !infos.isEmpty else {
                return ProviderSection(id: "deepseek", name: "DeepSeek", symbol: "waveform.path.ecg", metrics: [], error: "No balance data", needsLogin: false)
            }
            var metrics: [QuotaMetric] = []
            for info in infos {
                let currency = (info["currency"] as? String) ?? "USD"
                let totalStr = (info["total_balance"] as? String) ?? "0"
                let toppedStr = (info["topped_up_balance"] as? String) ?? "0"
                let grantedStr = (info["granted_balance"] as? String) ?? "0"
                let total = Double(totalStr) ?? 0.0
                let topped = Double(toppedStr) ?? 0.0
                let granted = Double(grantedStr) ?? 0.0
                metrics.append(QuotaMetric(
                    id: "ds-\(currency)",
                    label: "Balance (\(currency))",
                    percent: nil,
                    fraction: nil,
                    primaryValue: formatCurrency(total, currency: currency),
                    subtitle: "topped \(formatCurrency(topped, currency: currency)) · bonus \(formatCurrency(granted, currency: currency))",
                    isWarning: total < 1.0
                ))
            }
            return ProviderSection(id: "deepseek", name: "DeepSeek", symbol: "waveform.path.ecg", metrics: metrics, error: nil, needsLogin: false)
        }
    }
}
