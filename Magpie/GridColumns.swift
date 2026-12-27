//
//  GridColumns.swift
//  Magpie
//

import Foundation

/// The grid's column count (stored under `GridDensity.key`, like Settings →
/// density). Observed, not `@AppStorage` on the gallery: only views that read
/// `count` (the grid's layout, the view panel's slider) re-render when it
/// changes. As `@AppStorage`, every pinch re-ran the whole gallery body —
/// filtering and hashing every asset (~13 ms at 2,000 assets) in the very
/// frame the cards should start moving.
@Observable
final class GridColumns {
    static let shared = GridColumns()

    /// Column counts the user can pick (gaps tighten with density).
    static let range: ClosedRange<Int> = 2...12

    var count: Double {
        didSet {
            guard count != oldValue else { return }
            UserDefaults.standard.set(count, forKey: GridDensity.key)
        }
    }

    @ObservationIgnored private var observer: NSObjectProtocol?

    private init() {
        let stored = UserDefaults.standard.double(forKey: GridDensity.key)
        count = stored > 0 ? stored : 4
        // Settings writes the same key through @AppStorage.
        observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                let stored = UserDefaults.standard.double(forKey: GridDensity.key)
                if let self, stored > 0, stored != self.count { self.count = stored }
            }
        }
    }
}
