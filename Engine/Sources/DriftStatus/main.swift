import Foundation
import RemoteCore
import HostKit

// A status hook must never affect approvals or print a tool's input.
guard CommandLine.arguments.count == 2,
      let tool = AgentStatus.Tool(rawValue: CommandLine.arguments[1]) else {
    FileHandle.standardError.write(Data("Usage: drift-status 'Codex' | 'Claude Code'\n".utf8))
    exit(64)
}
var input = Data()
while input.count <= 2_097_152 {
    guard let next = try? FileHandle.standardInput.read(upToCount: 32_768), !next.isEmpty else { break }
    input.append(next)
}
try? ActivityStore.record(input, from: tool)
