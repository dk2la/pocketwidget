import SwiftUI

/// The cloth color of each parked file, from its name — stable between
/// launches. It marks the file's row in the list.
enum ShelfBook {
    private static let cloths = [
        Color(red: 0.80, green: 0.31, blue: 0.28), // red
        Color(red: 0.90, green: 0.62, blue: 0.22), // amber
        Color(red: 0.33, green: 0.62, blue: 0.42), // green
        Color(red: 0.30, green: 0.50, blue: 0.85), // blue
        Color(red: 0.56, green: 0.42, blue: 0.80), // violet
        Color(red: 0.25, green: 0.62, blue: 0.66), // teal
        Color(red: 0.84, green: 0.79, blue: 0.67), // cream
    ]

    /// Keyed by item; neighbours never share a color.
    static func colors(for items: [ShelfStore.Item]) -> [UUID: Color] {
        var colors: [UUID: Color] = [:]
        var previous: Int?
        for item in items {
            var index = stableHash(item.name) / 7 % cloths.count
            if index == previous { index = (index + 3) % cloths.count }
            colors[item.id] = cloths[index]
            previous = index
        }
        return colors
    }

    /// `hashValue` is seeded per launch; rows must keep their color.
    private static func stableHash(_ text: String) -> Int {
        text.unicodeScalars.reduce(5381) { ($0 &* 33 &+ Int($1.value)) & 0xFFFFFF }
    }
}
