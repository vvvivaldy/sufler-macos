import Foundation

/// GitHub Copilot's local SDK transport (stdio JSON-RPC). Each invocation
/// owns exactly one connection. No listening socket or client-side token.
final class CopilotSession {
    typealias Object = PlanProcess.Object
    static let arguments = [
        "--headless", "--stdio", "--no-auto-update", "--no-custom-instructions", "--disable-builtin-mcps",
        "--available-tools", "--no-ask-user", "--sync-session=off", "--disable-client-telemetry",
        "--no-bash-env", "--no-color", "--log-level", "error",
    ]
    private let cli: PlanProcess
    private var serial = 0
    private let id = UUID().uuidString
    private var partial = ""
    private var final = ""
    private var idle = false
    private let update: (String) -> Void

    init(_ cli: PlanProcess, update: @escaping (String) -> Void = { _ in }) throws {
        self.cli = cli
        self.update = update
        let handshake = try call("connect", ["supportedTaskKinds": ["agent"]])
        guard (handshake["protocolVersion"] as? Int ?? 0) >= 4 else {
            throw Issue("Обновите GitHub Copilot CLI для подключения к Суфлёру.")
        }
        let auth = try call("auth.getStatus")
        guard auth["isAuthenticated"] as? Bool == true,
            ["user", "account", "gh-cli"].contains(auth["authType"] as? String ?? "")
        else { throw Issue("Войдите в GitHub Copilot через copilot login.") }
    }

    private func call(_ method: String, _ params: Object = [:]) throws -> Object {
        serial += 1
        let request: Object = ["jsonrpc": "2.0", "id": serial, "method": method, "params": params]
        let payload = try JSONSerialization.data(withJSONObject: request)
        try cli.send(Data("Content-Length: \(payload.count)\r\n\r\n".utf8) + payload)
        while true {
            let frame = try cli.next(framed: true)
            if let response = frame["id"] as? Int, frame["method"] == nil {
                guard response == serial, frame["error"] == nil else { throw PlanProcess.invalid }
                return frame["result"] as? Object ?? [:]
            }
            try event(frame)
        }
    }

    private func event(_ frame: Object) throws {
        // Never service requests for tools, permissions, credentials or user input.
        guard frame["id"] == nil else { throw PlanProcess.invalid }
        guard frame["method"] as? String == "session.event", let params = frame["params"] as? Object,
            params["sessionId"] as? String == id, let event = params["event"] as? Object
        else { return }
        let data = event["data"] as? Object ?? [:]
        switch event["type"] as? String {
        case "assistant.message_delta":
            partial += data["deltaContent"] as? String ?? ""
            if !partial.isEmpty { update(partial) }
        case "assistant.message":
            if let tools = data["toolRequests"] as? [Object], !tools.isEmpty { throw PlanProcess.invalid }
            final = data["content"] as? String ?? ""
        case "session.idle": idle = true
        case "session.error", "tool.execution_start", "session.abort", "permission.requested": throw PlanProcess.invalid
        default: break
        }
    }

    func usage() throws -> PlanUsage { .copilot(try call("account.getQuota")) }

    func models() throws -> [String] {
        let reply = try call("models.list")
        return (reply["models"] as? [Object] ?? []).compactMap { item -> String? in
            guard let name = item["id"] as? String, name != "auto",
                (item["policy"] as? Object)?["state"] as? String != "disabled",
                (try? ProviderProfile(.copilot, model: name).normalized()) != nil
            else { return nil }
            return name
        }.sorted()
    }

    func answer(model: String, system: String, text: String) throws -> String {
        guard try models().contains(model) else { throw Issue("Выберите модель из списка GitHub Copilot.") }
        let created = try call(
            "session.create",
            [
                "sessionId": id, "model": model, "policy": ["allowedModels": [model]],
                // The cross-session store and the per-session event journal are distinct.
                // Keep the latter under the per-request directory even during cancellation.
                "workingDirectory": cli.folder.path, "configDirectory": cli.folder.path, "enableConfigDiscovery": false,
                "systemMessage": ["mode": "replace", "content": system], "events": ["streaming": true],
                "tools": ["definitions": [], "availableTools": []], "permissions": ["request": true],
                "hooks": ["enableRepositoryHooks": false, "enableHostHooks": false], "skills": ["enabled": false],
                "git": ["enableHostGitOperations": false], "github": ["telemetryEnabled": false],
                "state": [
                    "infiniteSessions": ["enabled": false], "enableCrossSessionStore": false,
                    "skipEmbeddingRetrieval": true,
                ] as Object,
            ])
        guard created["sessionId"] as? String == id else { throw PlanProcess.invalid }
        _ = try call("session.send", ["sessionId": id, "prompt": text])
        while !idle { try event(cli.next(framed: true)) }
        let result = final.clean.isEmpty ? partial : final
        guard !result.clean.isEmpty else { throw PlanProcess.invalid }
        return result
    }
}
