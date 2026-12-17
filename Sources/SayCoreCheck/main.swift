import Foundation

// Bounded checks, no XCTest, no network, no Keychain, no audio. Run: swift run SayCoreCheck
chunkerChecks()
coreChecks()
await asyncChecks()
await realtimeChecks()

print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
