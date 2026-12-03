// sensai-authn: asks the person at the Mac to confirm a sensai-osint decision with Touch ID (or the Mac login).
//
//   sensai-authn "<reason>"   → prints the method ("biometry" or "passcode") and exits 0 when confirmed;
//                               exits 1 when refused or unavailable.
//
// It handles no secrets; keys live in the Keychain and are read in-process by the engine.

import Foundation
import LocalAuthentication

func refuse(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

guard CommandLine.arguments.count == 2 else { refuse("usage: sensai-authn \"<reason>\"") }
let reason = String(CommandLine.arguments[1].prefix(200))
let context = LAContext()
var availability: NSError?
let policy: LAPolicy = .deviceOwnerAuthentication  // Touch ID, falling back to the Mac login
guard context.canEvaluatePolicy(policy, error: &availability) else { refuse("authentication unavailable") }

let done = DispatchSemaphore(value: 0)
var confirmed = false
context.evaluatePolicy(policy, localizedReason: reason) { success, _ in
    confirmed = success
    done.signal()
}
done.wait()
guard confirmed else { refuse("not confirmed") }
let method = context.biometryType == .none ? "passcode" : "biometry"
FileHandle.standardOutput.write(Data((method + "\n").utf8))
