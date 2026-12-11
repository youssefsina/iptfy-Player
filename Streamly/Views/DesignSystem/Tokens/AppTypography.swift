import SwiftUI

/// Type scale on the system font (SF Pro). Sizes follow macOS defaults
/// (body 13 pt) and only step up where hierarchy needs it.
enum AppTypography {
    /// Hero title on Home and details pages.
    static let hero = Font.system(size: 34, weight: .bold)
    /// Large page titles (rare: the toolbar usually carries the title).
    static let pageTitle = Font.system(size: 26, weight: .bold)
    /// Shelf and section headings.
    static let sectionTitle = Font.system(size: 17, weight: .semibold)
    /// Panel headings (Live TV channel column, settings groups).
    static let panelTitle = Font.system(size: 15, weight: .semibold)
    /// Poster and card titles.
    static let mediaTitle = Font.system(size: 13, weight: .medium)
    static let body = Font.system(size: 13)
    static let bodyEmphasized = Font.system(size: 13, weight: .semibold)
    /// Descriptions under titles.
    static let secondary = Font.system(size: 12)
    /// Year, rating, duration, counts.
    static let metadata = Font.system(size: 11, weight: .medium)
    /// Small capsule badges.
    static let badge = Font.system(size: 10, weight: .bold)
    static let sidebarLabel = Font.system(size: 13)
    static let button = Font.system(size: 13, weight: .semibold)
    /// Player title and time codes.
    static let playerTitle = Font.system(size: 15, weight: .semibold)
    static let timecode = Font.system(size: 12, weight: .medium).monospacedDigit()
    /// Synopsis on details pages.
    static let synopsis = Font.system(size: 14)
}
