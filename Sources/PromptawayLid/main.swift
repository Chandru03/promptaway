import Darwin
import IOKit
import IOKit.pwr_mgt

// Started by Promptaway while it keeps the Mac awake with its lid closed. It only waits.
// If Promptaway quits or crashes and no other copy takes over, it lets the lid put the Mac to sleep again.
// It also keeps the displays on, because in a closed Mac only macOS itself can wake them. Being here, that survives a restart of Promptaway.

guard CommandLine.arguments.count > 1 else { exit(64) }
signal(SIGPIPE, SIG_IGN); signal(SIGHUP, SIG_IGN); signal(SIGINT, SIG_IGN); signal(SIGTERM, SIG_IGN)
var lit: IOPMAssertionID = 0
func text(_ value: String) -> CFString { CFStringCreateWithCString(nil, value, CFStringBuiltInEncodings.UTF8.rawValue) }      // without Foundation, to stay tiny
IOPMAssertionCreateWithName(text("PreventUserIdleDisplaySleep"), IOPMAssertionLevel(kIOPMAssertionLevelOn), text("Promptaway keeps a closed Mac usable"), &lit)
var byte: UInt8 = 0
while true {                               // returns only when Promptaway's end of the pipe is gone
    let count = read(0, &byte, 1)
    if count == 0 || (count < 0 && errno != EINTR) { break }
}
sleep(CommandLine.arguments.count > 2 ? UInt32(CommandLine.arguments[2]) ?? 30 : 30)
let claim = open(CommandLine.arguments[1], O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
guard claim < 0 || flock(claim, LOCK_EX | LOCK_NB) == 0 else { exit(3) }       // a new copy holds the lid now
let mark = CommandLine.arguments[1] + ".sleep"
if access(mark, F_OK) == 0 {               // Promptaway had switched sleep off altogether, with the person's permission
    var pid: pid_t = 0, status: Int32 = 0
    let words: [String] = ["/usr/bin/sudo", "-n", "/usr/bin/pmset", "-a", "disablesleep", "0"]
    var arguments: [UnsafeMutablePointer<CChar>?] = words.map { strdup($0) } + [nil]
    if posix_spawn(&pid, "/usr/bin/sudo", nil, nil, &arguments, environ) == 0, waitpid(pid, &status, 0) == pid, status == 0 { unlink(mark) }
}
var connection: io_connect_t = 0
let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
guard IOServiceOpen(root, mach_task_self_, 0, &connection) == kIOReturnSuccess else { exit(1) }
var off: UInt64 = 0
exit(IOConnectCallScalarMethod(connection, UInt32(kPMSetClamshellSleepState), &off, 1, nil, nil) == kIOReturnSuccess ? 0 : 1)
