import Foundation

/// A single path for the CLI, MCP, the live lab and the offline tests.
struct Runner {
    let ledger: Ledger
    let source: TaskSource
    let desktop: Desktop
    var interrupted: () -> Bool = { false }
    var now: () -> Double = { Date().timeIntervalSince1970 }

    static func live(for request: Request? = nil, interrupted: @escaping () -> Bool = { false }) throws -> Runner {
        let ledger = try Ledger()
        // A stopped app can have no open WAL. Launch before opening its store,
        // but only for a new, authorized action while holding the desktop lock.
        if let request, request.launch,
            try ledger.previous(request, now: Date().timeIntervalSince1970) == nil
        {
            try HostLauncher.openIfNeeded(cancelled: interrupted)
        }
        return Runner(ledger: ledger, source: try TaskStore(), desktop: MacDesktop(), interrupted: interrupted)
    }

    func run(_ request: Request) throws -> Object {
        let start = clockNow()
        if let ticket = try ledger.previous(request, now: now()) {
            var answer = collect(ticket, wait: request.wait, start: start)
            answer["reused"] = true
            return answer
        }
        try checkLast()
        let baseline = try request.check.map { try desktop.baseline($0) }
        let ticket = try Ticket(request, source: source, evidence: baseline, time: now())
        var committed = false
        do {
            try checkCancellation()
            try desktop.submit(request.prompt(marker: ticket.marker)) {
                try checkCancellation()
                guard try source.latest() == ticket.floor else { throw TaskStore.changed }
                try ledger.save(ticket)
                committed = true
            }
            guard committed else { throw Problem("not_sent", "No submission was prepared.") }
        } catch {
            guard committed else { throw error }
            return uncertain(ticket, code: "dispatch_interrupted", start: start)
        }
        let dispatch = Int((clockNow() - start) * 1000)
        var result = collect(ticket, wait: request.wait, start: start)
        result["dispatch_ms"] = dispatch
        return result
    }

    func result(id: String, wait: Int) throws -> Object {
        collect(try ledger.ticket(id), wait: wait, start: clockNow())
    }

    func result(args: Object, defaultWait: Int) throws -> Object {
        try args.allow(["id", "key", "wait_seconds"])
        guard (args["id"] == nil) != (args["key"] == nil) else {
            throw Problem.invalid("Provide either the receipt id or the original step key.")
        }
        let wait = try args.waitSeconds(default: defaultWait)
        if args["key"] != nil {
            return collect(try ledger.ticket(key: args.string("key")), wait: wait, start: clockNow())
        }
        return try result(id: args.string("id"), wait: wait)
    }

    private func checkCancellation() throws {
        if interrupted() { throw Problem("cancelled", "The client stopped waiting before submission.") }
    }

    // Guard the gap between a zero-wait send and the first native task record.
    // The live Session menu also has to be idle, even for tasks started outside DiveTap.
    private func checkLast() throws {
        guard var last = ledger.tickets.last, last.store == source.identity,
            now() - last.created < 300
        else { return }
        if let task = try source.lookup(last) {
            try last.bind(task)
            if ["active", "running", "pending", "queued"].contains(task.state) {
                throw Problem("busy", "Another task is active. Wait for Skydive to finish.")
            }
        } else if now() - last.created < 30 {
            throw Problem(
                "in_flight",
                "An earlier handoff is still unconfirmed. Check the original receipt before continuing.")
        }
    }

    private func output(_ ticket: Ticket, _ state: String, start: Double, extra: Object = [:]) -> Object {
        var object: Object = [
            "id": ticket.id, "status": state, "verified": state == "verified",
            "receipt": ticket.row == nil ? "awaiting_record" : "matched",
            "elapsed_ms": Int((clockNow() - start) * 1000),
        ]
        object.merge(extra) { _, new in new }
        return object
    }

    private func uncertain(_ ticket: Ticket, code: String, start: Double) -> Object {
        output(
            ticket, "unconfirmed", start: start,
            extra: [
                "code": code,
                "next":
                    "Inspect Skydive. Use divetap_result with this id to check again. Do not repeat the action.",
            ])
    }

    private func collect(_ original: Ticket, wait: Int, start: Double) -> Object {
        var ticket = original
        let deadline = clockNow() + Double(wait)
        do {
            repeat {
                if interrupted() { return uncertain(ticket, code: "wait_cancelled", start: start) }
                if let task = try source.lookup(ticket) {
                    let first = ticket.row == nil
                    try ticket.bind(task)
                    if first { try ledger.save(ticket) }
                    switch task.state {
                    case "active", "running", "pending", "queued": break
                    case "done":
                        if let reason = task.reason, reason != "success" {
                            return uncertain(ticket, code: "native_unsuccessful", start: start)
                        }
                        if let title = task.title,
                            let reply = Reply(title: title, marker: ticket.marker, fields: ticket.fields)
                        {
                            let hash = digest(title)
                            if let bound = ticket.replyHash, bound != hash { throw TaskStore.changed }
                            if ticket.replyHash == nil {
                                ticket.replyHash = hash
                                try ledger.save(ticket)
                            }
                            return try finish(&ticket, reply: reply, start: start)
                        }
                        // The final title can be a separate commit, shortly after the state change.
                        if ticket.firstIncomplete == nil {
                            ticket.firstIncomplete = now()
                            try ledger.save(ticket)
                        }
                        if let since = ticket.firstIncomplete, now() - since >= 1 {
                            return uncertain(ticket, code: "missing_or_invalid_title", start: start)
                        }
                    case "cancelled", "canceled", "aborted", "failed", "error":
                        return uncertain(ticket, code: "native_stopped", start: start)
                    default:
                        return uncertain(ticket, code: "unknown_native_state", start: start)
                    }
                } else if now() - ticket.created > 12 {
                    return uncertain(ticket, code: "no_matching_record", start: start)
                }
                if clockNow() >= deadline { break }
                source.waitForChange(min(0.12, deadline - clockNow()))
            } while true
            return output(
                ticket, "pending", start: start,
                extra: [
                    "next": "Call divetap_result with this id. The Mac may still be active. Do not resubmit."
                ])
        } catch {
            return uncertain(ticket, code: (error as? Problem)?.code ?? "receipt_error", start: start)
        }
    }

    private func finish(_ ticket: inout Ticket, reply: Reply, start: Double) throws -> Object {
        var state = reply.status
        var data: Object = ["source": "skydive_title", "untrusted": true]
        if let fields = reply.values {
            data["data"] = fields
        } else {
            data[state == "needs_input" ? "question" : state == "blocked" ? "reason" : "answer"] = reply.text
        }
        if state == "reported", let evidence = ticket.evidence {
            // Never let an unrelated desktop change hours later satisfy a missed check.
            if ticket.proof == nil {
                ticket.proof = now() - ticket.created < 120 && desktop.verify(evidence)
                try ledger.save(ticket)
            }
            state = ticket.proof == true ? "verified" : "unverified"
            data["check"] = "new_static_label"
        }
        return output(ticket, state, start: start, extra: data)
    }
}
