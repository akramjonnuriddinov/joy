import Darwin

public enum Processes {
    /// True if a running program's real path contains `part`.
    public static func isUsing(_ part: String) -> Bool {
        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        var buffer = [CChar](repeating: 0, count: 4096)
        return pids.prefix(Int(max(count, 0))).contains { pid in
            proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 && String(cString: buffer).contains(part)
        }
    }
}
