// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation

/// App and window names as a person types them. Some apps put invisible formatting marks in their
/// names: WhatsApp's display name and window title start with a left-to-right mark (U+200E), so
/// `app WhatsApp` matched nothing while the list seemed to show exactly that name.
public enum DisplayName {
    /// The name without invisible formatting characters (Unicode category Cf: direction marks,
    /// isolates, zero-width joiners) and surrounding spaces.
    public static func visible(_ name: String) -> String {
        let scalars = name.unicodeScalars.filter { $0.properties.generalCategory != .format }
        return String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The form two names are compared in: visible, and ignoring case, accents and character width,
    /// so "whatsapp", "WhatsApp" and "‎WhatsApp" are one name, as are "Facetime" and "FaceTime".
    public static func key(_ name: String) -> String {
        visible(name).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// The bundle's own name from its path ("/Applications/WhatsApp.app" → "WhatsApp"), which
    /// stays English when the display name is localised ("Rechner" is Calculator.app).
    public static func bundleName(ofPath path: String) -> String? {
        let last = (path.hasSuffix("/") ? String(path.dropLast()) : path).split(separator: "/").last.map(String.init)
        guard let last, last.lowercased().hasSuffix(".app") else { return nil }
        return String(last.dropLast(4))
    }
}
