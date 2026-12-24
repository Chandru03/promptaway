import Darwin

/// What macOS says about another process of this user.
enum Processes {
    /// False too for a process that has exited but whose parent hasn't noticed yet.
    static func isAlive(_ pid: Int32) -> Bool { kill(pid, 0) == 0 ? parent(pid) != nil : errno == EPERM }

    static func parent(_ pid: Int32) -> Int32? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size ? Int32(bitPattern: info.pbi_ppid) : nil
    }

    static func path(_ pid: Int32) -> String {
        var buffer = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : ""
    }

    /// Started by us, or left behind by an earlier run of this app. A reused process id belongs to someone else.
    static func isOurs(_ pid: Int32) -> Bool { isAlive(pid) && [getpid(), 1].contains(parent(pid)) }
}
