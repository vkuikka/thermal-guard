import Foundation
import ObjectiveC

/// The charge limit of macOS 26.4 and later on Apple silicon, the same setting as in System Settings, Battery. macOS
/// keeps it, also after the app quits and after a restart. Apple silicon has no SMC key for a charge limit like
/// "BCLM" on Intel, and macOS 26.7 removed the keys that stop charging ("CHTE", "CH0B", "CH0C").
///
/// The app sets the limit through `PowerUISmartChargeClient` in the private PowerUI framework. It needs no root. On an
/// M2 Pro with macOS 26.7 the choices were 80, 85, 90, 95 and 100. `enableMCL:` sets the limit to 80, so the app turns
/// the limit on first and then sets the percent.
public enum MacOSChargeLimit {
    public struct State: Equatable, Sendable {
        /// The limit in the percent that macOS shows. 100 when the limit is off.
        public let limit: Int
        /// The limits that macOS accepts, for example [80, 85, 90, 95, 100].
        public let choices: [Int]
    }

    private typealias BoolCall = @convention(c) (AnyObject, Selector) -> Bool
    private typealias CountCall = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSError?>?) -> UInt64
    private typealias ByteCall = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSError?>?) -> UInt8
    private typealias ObjectCall = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSError?>?) -> AnyObject?
    private typealias SwitchCall = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSError?>?) -> Bool
    private typealias SetCall = @convention(c) (AnyObject, Selector, UInt8, UnsafeMutablePointer<NSError?>?) -> Bool

    /// The PowerUI client, or nil on a Mac or a macOS version without the limit.
    private static let client: (object: AnyObject, type: AnyClass)? = {
        guard SMCReader.isAppleSilicon,
              Bundle(path: "/System/Library/PrivateFrameworks/PowerUI.framework")?.load() == true,
              let type = NSClassFromString("PowerUISmartChargeClient") as? NSObject.Type else { return nil }
        let needed = ["initWithClientName:", "isMCLSupported", "isMCLCurrentlyEnabled:", "getMCLLimitWithError:",
                      "availableChargeLimitsWithError:", "enableMCL:", "disableMCL:", "setMCLLimit:error:"]
        guard needed.allSatisfy({ class_getInstanceMethod(type, NSSelectorFromString($0)) != nil }),
              let made = type.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue()
                .perform(NSSelectorFromString("initWithClientName:"), with: "Thermal Guard")?.takeUnretainedValue()
        else { return nil }
        let object = made as AnyObject
        guard call("isMCLSupported", as: BoolCall.self, on: (object, type))(object, NSSelectorFromString("isMCLSupported"))
        else { return nil }
        return (object, type)
    }()

    private static func call<T>(_ name: String, as: T.Type, on c: (object: AnyObject, type: AnyClass)) -> T {
        unsafeBitCast(method_getImplementation(class_getInstanceMethod(c.type, NSSelectorFromString(name))!), to: T.self)
    }

    /// The limit now, or nil on a Mac without it.
    public static func read() -> State? {
        guard let c = client else { return nil }
        var error: NSError?
        let enabled = call("isMCLCurrentlyEnabled:", as: CountCall.self, on: c)(c.object, NSSelectorFromString("isMCLCurrentlyEnabled:"), &error)
        guard error == nil else { return nil }
        let limit = Int(call("getMCLLimitWithError:", as: ByteCall.self, on: c)(c.object, NSSelectorFromString("getMCLLimitWithError:"), &error))
        guard error == nil else { return nil }
        let list = call("availableChargeLimitsWithError:", as: ObjectCall.self, on: c)(c.object, NSSelectorFromString("availableChargeLimitsWithError:"), &error)
        let choices = ((list as? [NSNumber])?.map(\.intValue) ?? []).filter { (1...100).contains($0) }
        return State(limit: enabled != 0 && limit < 100 ? limit : 100,
                     choices: choices.isEmpty ? [80, 85, 90, 95, 100] : Array(Set(choices + [100])).sorted())
    }

    /// Sets the limit. 100 turns it off. Returns an error message, or nil when macOS has the new limit.
    public static func set(_ percent: Int) -> String? {
        guard let c = client else { return "This Mac has no charge limit in macOS." }
        var error: NSError?
        if percent >= 100 {
            guard call("disableMCL:", as: SwitchCall.self, on: c)(c.object, NSSelectorFromString("disableMCL:"), &error)
            else { return message(error) }
        } else {
            guard call("enableMCL:", as: SwitchCall.self, on: c)(c.object, NSSelectorFromString("enableMCL:"), &error),
                  call("setMCLLimit:error:", as: SetCall.self, on: c)(c.object, NSSelectorFromString("setMCLLimit:error:"),
                                                                       UInt8(clamping: percent), &error)
            else { return message(error) }
        }
        // macOS can accept a limit and keep the old one, so the app reads it back.
        for _ in 0..<5 {
            if read()?.limit == min(percent, 100) { return nil }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return "macOS did not accept a charge limit of \(percent)%."
    }

    private static func message(_ error: NSError?) -> String {
        "Could not set the charge limit" + (error.map { ": \($0.localizedDescription)" } ?? ".")
    }
}
