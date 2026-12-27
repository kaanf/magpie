//
//  GridColumns.swift
//  Magpie
//

import Foundation

/// The grid's column count. Observed, not `@AppStorage` on the gallery: only
/// views that read `count` (the grid's layout, the sliders) re-render when it
/// changes. As `@AppStorage`, every pinch re-ran the whole gallery body —
/// filtering and hashing every asset (~13 ms at 2,000 assets) in the very
/// frame the cards should start moving.
@Observable
final class GridColumns {
    static let shared = GridColumns()
    static let key = "gridColumns"

    /// Column counts the user can pick (gaps tighten with density).
    static let range: ClosedRange<Int> = 2...12

    var count: Double {
        didSet {
            guard count != oldValue else { return }
            UserDefaults.standard.set(count, forKey: Self.key)
        }
    }

    private init() {
        let stored = UserDefaults.standard.double(forKey: Self.key)
        count = stored > 0 ? stored : 4
    }
}
