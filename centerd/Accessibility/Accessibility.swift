import Cocoa

public protocol Accessibility {

    nonisolated func isProcessTrusted() -> Bool

    nonisolated func promptForAccessbility()

}

public class SystemAccessibility: Accessibility {

    public nonisolated func isProcessTrusted() -> Bool {
        return AXIsProcessTrusted()
    }

    public nonisolated func promptForAccessbility() {
        let options: NSDictionary = [
            kAXTrustedCheckOptionPrompt.takeRetainedValue() as NSString: true
        ]
        AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

}
