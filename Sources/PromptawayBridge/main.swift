import Darwin
import Foundation

// VS Code starts Claude Code through this program (its claudeProcessWrapper setting).
// It runs the user's own claude unchanged, passes everything between it and VS Code,
// and lets Promptaway join the same conversation over a private socket.
//
// The rule that matters most: VS Code must never notice if Promptaway quits, hangs or was never there.

let command = Array(CommandLine.arguments.dropFirst())
guard let program = command.first else {
    FileHandle.standardError.write(Data("Usage: PromptawayBridge <claude> [arguments]\n".utf8))
    exit(64)
}

/// Becomes the real program, so we add nothing at all.
func stepAside() -> Never {
    var arguments: [UnsafeMutablePointer<CChar>?] = command.map { strdup($0) } + [nil]
    execv(program, &arguments)
    perror("Promptaway could not start \(program)")
    exit(127)
}

// Only streaming conversations can be shared. VS Code also runs claude for short questions.
guard let flag = command.firstIndex(of: "--input-format"), command.indices.contains(flag + 1), command[flag + 1] == "stream-json" else { stepAside() }

signal(SIGPIPE, SIG_IGN)
var toClaude: [Int32] = [0, 0], fromClaude: [Int32] = [0, 0]
guard pipe(&toClaude) == 0, pipe(&fromClaude) == 0 else { stepAside() }
for descriptor in toClaude + fromClaude { _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC) }

var actions: posix_spawn_file_actions_t?
posix_spawn_file_actions_init(&actions)
posix_spawn_file_actions_adddup2(&actions, toClaude[0], 0)
posix_spawn_file_actions_adddup2(&actions, fromClaude[1], 1)
var attributes: posix_spawnattr_t?
posix_spawnattr_init(&attributes)
var restored = sigset_t()          // give claude the normal SIGPIPE behaviour back
sigemptyset(&restored); sigaddset(&restored, SIGPIPE)
posix_spawnattr_setsigdefault(&attributes, &restored)
posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSIGDEF))

var claude: pid_t = 0
var arguments: [UnsafeMutablePointer<CChar>?] = command.map { strdup($0) } + [nil]
guard posix_spawn(&claude, program, &actions, &attributes, &arguments, environ) == 0 else { stepAside() }
close(toClaude[0]); close(fromClaude[1])

let bridge = Bridge(claude: claude, input: toClaude[1], output: fromClaude[0])
var signals: [DispatchSourceSignal] = []
for number in [SIGTERM, SIGINT, SIGHUP] {
    signal(number, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
    source.setEventHandler { kill(claude, number) }
    source.resume()
    signals.append(source)
}
bridge.start()

var status: Int32 = 0
while waitpid(claude, &status, 0) == -1, errno == EINTR {}
bridge.finish()
let signalled = status & 0x7f
exit(signalled == 0 ? (status >> 8) & 0xff : 128 + signalled)
