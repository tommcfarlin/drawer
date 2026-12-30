import os

/// Signpost intervals for the slow paths, so Instruments (or `log stream`) can time
/// them. With nobody recording, `OSSignposter` does almost nothing.
/// Subsystem `co.pressware.drawer`, category `perf`.
enum Perf {
    static let signposter = OSSignposter(subsystem: "co.pressware.drawer", category: "perf")

    /// Runs `body` inside a named interval and returns its result.
    static func interval<T>(_ name: StaticString, _ body: () throws -> T) rethrows -> T {
        let id = signposter.makeSignpostID()
        let state = signposter.beginInterval(name, id: id)
        defer { signposter.endInterval(name, state) }
        return try body()
    }
}
