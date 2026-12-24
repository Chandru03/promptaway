import Foundation

/// macOS lets only administrators switch off sleep for good, or change Low Power Mode. The person allows it once, in macOS's own password window,
/// which we never see. It adds a rule for exactly these `pmset` commands and nothing else, and a job that allows sleep again whenever the Mac starts.
public enum PowerPermission {
    static let rule = "/etc/sudoers.d/promptaway", reset = "/Library/LaunchDaemons/com.promptaway.power-reset.plist"
    static let commands = ["-a disablesleep 0", "-a disablesleep 1"] + ["-b", "-c"].flatMap { source in (0...2).map { "\(source) lowpowermode \($0)" } }

    public static var isAllowed: Bool { FileManager.default.fileExists(atPath: rule) }

    /// By number, so no name can change what the rule means.
    static func ruleText(user: UInt32) -> String {
        "# Lets Promptaway keep this Mac awake with its lid closed, and use Low Power Mode. Nothing else.\n"
            + "#\(user) ALL=(root) NOPASSWD: " + commands.map { "/usr/bin/pmset \($0)" }.joined(separator: ", ") + "\n"
    }
    static let resetText = """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0"><dict>
      <key>Label</key><string>com.promptaway.power-reset</string>
      <key>ProgramArguments</key><array><string>/usr/bin/pmset</string><string>-a</string><string>disablesleep</string><string>0</string></array>
      <key>RunAtLoad</key><true/>
    </dict></plist>

    """

    static func installScript(user: UInt32) -> String {
        func write(_ text: String, _ path: String, _ mode: String, check: String) -> String {
            "T=$(/usr/bin/mktemp /private/var/root/promptaway.XXXXXX) && echo \(Data(text.utf8).base64EncodedString()) | /usr/bin/base64 -D > \"$T\" && \(check) \"$T\" >/dev/null && /usr/bin/install -o root -g wheel -m \(mode) \"$T\" \(path); R=$?; /bin/rm -f \"$T\"; [ $R = 0 ]"
        }
        // The reset first: without it, the rule isn't added.
        return "{ \(write(resetText, reset, "0644", check: "/usr/bin/plutil -lint")); } && { \(write(ruleText(user: user), rule, "0440", check: "/usr/sbin/visudo -cf")); }"
    }

    /// Shows macOS's password window, so never on the main queue. Returns what went wrong, or nil.
    public static func ask() -> String? {
        asAdministrator(installScript(user: getuid()), "Promptaway wants to keep this Mac awake with its lid closed, and use Low Power Mode, but only in away mode.")
    }
    public static func remove() -> String? {
        asAdministrator("/usr/bin/pmset -a disablesleep 0; /bin/rm -f \(rule) \(reset)", "Promptaway will no longer change this Mac's power settings.")
    }

    private static func asAdministrator(_ script: String, _ prompt: String) -> String? {
        let result = run("/usr/bin/osascript", ["-e", "on run argv", "-e", "do shell script (item 1 of argv) with prompt (item 2 of argv) with administrator privileges", "-e", "end run", script, prompt], limit: 180)
        if result.ok { return nil }
        return result.text.contains("-128") ? "Nothing was changed." : "macOS didn't allow that change."
    }

    /// Only commands from the list above get through. `-n` never asks for a password.
    @discardableResult static func pmset(_ command: String) -> Bool {
        guard isAllowed, commands.contains(command) else { return false }
        return run("/usr/bin/sudo", ["-n", "/usr/bin/pmset"] + command.split(separator: " ").map(String.init), limit: 5).ok
    }

    static func run(_ program: String, _ arguments: [String], limit: Double) -> (ok: Bool, text: String) {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice; process.standardOutput = output; process.standardError = output
        guard (try? process.run()) != nil else { return (false, "") }
        let timer = DispatchWorkItem { process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + limit, execute: timer)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timer.cancel()
        return (process.terminationStatus == 0, String(decoding: data, as: UTF8.self))
    }
}
