//
//  Pasteboard.swift
//  Magpie
//

import AppKit

extension NSPasteboard {
    /// Replaces the contents with `text`.
    func setText(_ text: String) {
        clearContents()
        setString(text, forType: .string)
    }
}
