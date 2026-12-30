import Darwin

public enum Processes {
    /// True if a running program's path contains `part`, or if Node, Bun or Deno is running in a folder that does.
    public static func isUsing(_ part: String) -> Bool {
        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return pids.prefix(Int(max(count, 0))).contains { pid in
            guard let program = path(of: pid) else { return false }
            if program.contains(part) { return true }
            guard ["/node", "/bun", "/deno"].contains(where: program.hasSuffix) else { return false }
            return folder(of: pid).map { ($0 + "/").contains(part) } ?? false
        }
    }

    private static func path(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : nil
    }

    private static func folder(of pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        return withUnsafeBytes(of: &info.pvi_cdir.vip_path) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
    }
}
