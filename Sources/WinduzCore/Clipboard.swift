import Foundation
#if canImport(AppKit)
import AppKit
#endif

public enum Clipboard {
    /// Replace the clipboard's contents with plain text.
    public static func copy(_ text: String) {
        #if canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}
