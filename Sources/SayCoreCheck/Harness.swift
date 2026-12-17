import Foundation

var failures = 0

func check<T: Equatable>(_ name: String, _ got: T, _ want: T) {
    if got == want {
        print("PASS \(name)")
    } else {
        failures += 1
        print("FAIL \(name): got \(got), want \(want)")
    }
}

func checkTrue(_ name: String, _ cond: Bool) { check(name, cond, true) }

/// Runs op and returns false if it does not finish within the bound.
func within(_ seconds: Double, _ op: @escaping @Sendable () async -> Void) async -> Bool {
    await withTaskGroup(of: Bool.self) { g in
        g.addTask { await op(); return true }
        g.addTask {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            return false
        }
        let r = await g.next() ?? false
        g.cancelAll()
        return r
    }
}
