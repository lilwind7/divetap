import Foundation

let args = Array(CommandLine.arguments.dropFirst())
let command = args.first ?? "help"
switch command {
case "help", "--help", "-h": print(CLI.usage)
case "--version", "-V": print(version)
case "mcp" where args.count == 1: MCPServer().serve()
case "mcp" where args == ["mcp", "--resume-stdio-v1"]:
    MCPServer().serve(resuming: true)
case "lab" where args.count == 1: Lab().serve()
case "lab" where args.count == 3 && args[1] == "--row" && ["1", "2", "3"].contains(args[2]):
    Lab(row: Int(args[2])! - 1).serve(coverDesktop: true)
default:
    do {
        let result = try CLI.invoke(command, Array(args.dropFirst()))
        print(encode(result))
        switch result["status"] as? String {
        case "unconfirmed", "unverified", "blocked", "needs_input": exit(2)
        case "doctor" where result["ready"] as? Bool != true: exit(2)
        default: break
        }
    } catch {
        let issue =
            error as? Problem ?? Problem("internal_error", "Operation failed. Inspect Skydive before retrying.")
        print(encode(command == "run" ? issue.runFailure : issue.output))
        exit(1)
    }
}
