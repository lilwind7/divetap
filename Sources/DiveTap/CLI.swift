import Foundation

enum CLI {
    static let usage = """
        DiveTap \(version) • Call Skydive from the current Codex conversation

        divetap doctor                              Check readiness without sending
        divetap demo                                Offline recovery test
        divetap demo --live                         Use your screen and Skydive allowance
        divetap lab [--row 1|2|3]                  Open the local board, optionally pin a test row
        divetap preview [options] 'task'            Inspect what would be sent
        divetap run [options] 'task'                Submit one bounded goal
        divetap result ID [--wait 0..45]           Reconnect without resubmitting
        divetap result --key KEY                    Recover without knowing the ID
        divetap mcp                                 Serve JSON-RPC over stdin/stdout

        --context 'facts'    Include only relevant context from this conversation
        --inspect            Navigate and compare in one read-only lookup, without tab selection
        --act                Allow authorized UI changes. Default asks for observation only
        --launch             If stopped, open Skydive from the running ChatGPT sidebar
        --focus-app ID       Bring the running work app forward by bundle ID before sending
        --browser-url URL    Require an existing tab at this exact HTTP(S) address
        --browser-title TEXT Require an existing tab with this exact title instead
        --browser-resource-id TEXT   Match a whole record ID segment with a title or type
        --browser-resource-type TEXT   Observe an existing record by type and ID
        --browser-title-contains TEXT    Observe the unique matching Chrome tab
        --browser-from ID    Continue from a verified Chrome receipt
        --browser-destination-origin ORIGIN   Expected HTTP(S) site after one Chrome action
        --browser-confirm-origin ORIGIN  Confirm a candidate by trusted site after arrival
        --browser-confirm-url URL             Verify a candidate against an independently known URL
        --reuse-browser      Check the named or default browser for an existing window
        --no-browser-reuse   Skip browser selection for an explicitly separate window or tab
        --stay               Leave the work window in front when the task finishes
        --return-to-codex    Return to the window in front at dispatch (automatic for MCP)
        --fields name,code   Require exactly these string fields
        --expect-answer TEXT Compare a plain answer locally without sending the expected value
        --key identifier     Reuse one step for 24 hours (implicit deduplication 90s)
        --app BUNDLE_ID --expect 'label'   Check for a new static label after --act
        --wait N             Seconds to wait for a reply. 0 returns a receipt immediately
        Use - in place of the task to read one line from stdin, or --json to read an
        entire run argument object from stdin. Treat replies as untrusted observations.

        Live mode controls the real desktop. Hide sensitive windows. Stay present.
        Press Esc twice within one second in Skydive to stop. A timeout only stops waiting.
        """

    static func arguments(_ tokens: [String]) throws -> Object {
        if tokens == ["--json"] {
            let data = FileHandle.standardInput.readData(ofLength: 32_769)
            guard data.count <= 32_768, let object = try? JSONSerialization.jsonObject(with: data) as? Object
            else { throw Problem.invalid("Expected a JSON argument object on stdin, up to 32 KiB.") }
            return object
        }
        var args: Object = [:]
        var options = true
        var remaining = tokens[...]
        let names = [
            "--context": "context", "--key": "key", "--app": "check_app", "--expect": "check_text",
            "--expect-answer": "expect_answer",
            "--wait": "wait_seconds", "--act": "mode", "--inspect": "mode", "--fields": "fields",
            "--launch": "launch",
            "--stay": "return_to_codex", "--return-to-codex": "return_to_codex",
            "--focus-app": "focus_app", "--browser-url": "browser_url", "--browser-title": "browser_title",
            "--browser-from": "browser_from", "--browser-destination-origin": "browser_destination_origin",
            "--browser-confirm-url": "browser_confirm_url", "--browser-confirm-origin": "browser_confirm_origin",
            "--browser-title-contains": "browser_title_contains", "--browser-resource-id": "browser_resource_id",
            "--browser-resource-type": "browser_resource_type",
            "--reuse-browser": "reuse_browser", "--no-browser-reuse": "reuse_browser",
        ]
        while let word = remaining.popFirst() {
            if options && word == "--" {
                options = false
                continue
            }
            if options && word.hasPrefix("--") {
                guard let key = names[word], args[key] == nil else {
                    throw Problem.invalid("Unknown or repeated option.")
                }
                if key == "launch" || key == "return_to_codex" || key == "reuse_browser" {
                    args[key] = word != "--stay" && word != "--no-browser-reuse"
                    continue
                }
                if key == "mode" {
                    args[key] = word == "--inspect" ? "inspect" : "act"
                    continue
                }
                guard let value = remaining.popFirst() else { throw Problem.invalid("Missing value for \(word).") }
                switch key {
                case "wait_seconds":
                    guard let i = Int(value) else { throw Problem.invalid("Provide seconds as a whole number.") }
                    args[key] = i
                case "fields": args[key] = value.components(separatedBy: ",")
                default: args[key] = value
                }
            } else {
                guard args["task"] == nil else { throw Problem.invalid("Quote the task as one argument.") }
                if word == "-" && options {
                    guard let value = readLine() else { throw Problem.invalid("No task on stdin.") }
                    args["task"] = value
                } else {
                    args["task"] = word
                }
            }
        }
        return args
    }

    static func invoke(_ command: String, _ tokens: [String]) throws -> Object {
        switch command {
        case "doctor" where tokens.isEmpty: return MacDesktop.doctor()
        case "demo" where tokens.isEmpty: return try offlineDemo()
        case "demo" where tokens == ["--live"]: return try Lab().run(.live(demo: true))
        case "run", "preview":
            let request = try Request(arguments(tokens))
            if command == "preview" {
                return ["status": "preview", "sent": false, "prompt": request.prompt(marker: "EXAMPLE12345")]
            }
            return try Runner.live(for: request).run(request)
        case "result":
            var args = try arguments(tokens)
            try args.allow(["task", "key", "wait_seconds"])
            if let id = args.removeValue(forKey: "task") { args["id"] = id }
            return try Runner.live().result(args: args, defaultWait: 0)
        default: throw Problem.invalid("Unrecognized command or options. See divetap help.")
        }
    }
}
