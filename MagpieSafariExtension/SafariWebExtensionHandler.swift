//
//  SafariWebExtensionHandler.swift
//  MagpieSafariExtension
//
//  The extension's only native code. Saving itself goes straight from the
//  extension's JavaScript to the running Magpie app over 127.0.0.1 (see
//  BrowserExtensionBridge in the app). This handler covers the one thing the
//  JavaScript can't do: launch Magpie when it isn't running yet.
//

import AppKit
import SafariServices

final class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {

    func beginRequest(with context: NSExtensionContext) {
        let item = context.inputItems.first as? NSExtensionItem
        let message = item?.userInfo?[SFExtensionMessageKey] as? [String: Any]
        let action = message?["action"] as? String

        var reply: [String: Any] = ["ok": false]
        if action == "launchApp", let appURL = containingAppURL() {
            let config = NSWorkspace.OpenConfiguration()
            // A save opens the app behind Safari; only "Open" brings it to the front.
            config.activates = message?["activate"] as? Bool ?? true
            NSWorkspace.shared.openApplication(at: appURL, configuration: config) { _, _ in }
            reply = ["ok": true]
        }

        let response = NSExtensionItem()
        response.userInfo = [SFExtensionMessageKey: reply]
        context.completeRequest(returningItems: [response], completionHandler: nil)
    }

    /// The extension lives at Magpie.app/Contents/PlugIns/MagpieSafariExtension.appex,
    /// so the app is three folders up.
    private func containingAppURL() -> URL? {
        var url = Bundle.main.bundleURL
        for _ in 0..<3 { url.deleteLastPathComponent() }
        return url.pathExtension == "app" ? url : nil
    }
}
