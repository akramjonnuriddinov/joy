import Foundation

public enum Docker {
    /// Apps opened from Finder don't get the terminal's PATH, so look in the usual places.
    static var program: String? {
        ["/usr/local/bin/docker", "/opt/homebrew/bin/docker", NSHomeDirectory() + "/.docker/bin/docker",
         "/Applications/Docker.app/Contents/Resources/bin/docker"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    public static func buildCacheSize() -> Measurement {
        guard let program else { return .missing }
        guard let r = Shell.run(program, ["system", "df", "--format", "{{.Type}}|{{.Size}}"], timeout: 40),
              r.status == 0 else { return .unavailable(String(localized: "Docker isn't running")) }
        guard let size = parseBuildCache(r.output) else { return .unavailable(String(localized: "Couldn't read Docker's answer")) }
        return .size(size)
    }

    /// Removes the build cache only. Never images, containers or volumes.
    static func pruneBuildCache() throws {
        guard let program,
              let r = Shell.run(program, ["builder", "prune", "--all", "--force"], timeout: 600) else {
            throw CleanError.failed(String(localized: "Docker isn't available"))
        }
        if r.status != 0 { throw CleanError.failed(String(localized: "Docker couldn't clear its build cache")) }
    }

    static func parseBuildCache(_ output: String) -> Int64? {
        for line in output.split(separator: "\n") {
            let parts = line.split(separator: "|")
            if parts.count == 2, parts[0] == "Build Cache" { return parseSize(String(parts[1])) }
        }
        return nil
    }

    /// Docker writes sizes like "24.57GB", "139.5MB", "586.9kB" and "0B".
    static func parseSize(_ text: String) -> Int64? {
        let t = text.trimmingCharacters(in: .whitespaces)
        for (unit, factor) in [("TB", 1e12), ("GB", 1e9), ("MB", 1e6), ("kB", 1e3), ("B", 1.0)] where t.hasSuffix(unit) {
            return Double(t.dropLast(unit.count)).map { Int64(($0 * factor).rounded()) }
        }
        return nil
    }
}
