import CoreGraphics

/// Spacing scale (pt). Use these steps only.
enum AppSpacing {
    static let xxs: CGFloat = 4
    static let xs: CGFloat = 8
    static let sm: CGFloat = 12
    static let md: CGFloat = 16
    static let lg: CGFloat = 20
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
    static let xxxl: CGFloat = 40
    static let huge: CGFloat = 48

    static let scale: [CGFloat] = [xxs, xs, sm, md, lg, xl, xxl, xxxl, huge]

    /// Horizontal page margin: tighter on narrow windows.
    static func pageMargin(for width: CGFloat) -> CGFloat {
        width < 760 ? md : width < 1400 ? xl : xxl
    }
    /// Default page margin when the width isn't known.
    static let page: CGFloat = xl
    /// Longest comfortable line for synopsis text.
    static let readableWidth: CGFloat = 720
    /// Content stops growing past this on very large windows.
    static let maxContentWidth: CGFloat = 2000
}

/// Corner radii (continuous corners everywhere).
enum AppRadius {
    static let badge: CGFloat = 5
    static let control: CGFloat = 8
    static let poster: CGFloat = 8
    static let card: CGFloat = 10
    static let panel: CGFloat = 12
    static let dialog: CGFloat = 14
    static let video: CGFloat = 0
}

/// Layout metrics shared by grids and shelves.
enum AppLayout {
    static let posterAspect: CGFloat = 2.0 / 3.0
    static let landscapeAspect: CGFloat = 16.0 / 9.0
    static let sidebarWidth = (min: CGFloat(200), ideal: CGFloat(220), max: CGFloat(280))
    static let categoryColumnWidth = (min: CGFloat(180), ideal: CGFloat(210), max: CGFloat(280))
    static let channelColumnWidth = (min: CGFloat(240), ideal: CGFloat(300), max: CGFloat(400))
    static let minimumWindow = CGSize(width: 900, height: 580)
    /// Below this Live TV content width the category column collapses by itself,
    /// so the player keeps at least ~360 pt next to the channel list.
    static let liveCompactWidth: CGFloat = 820
    static let shelfPosterWidth: CGFloat = 140
    static let shelfLandscapeWidth: CGFloat = 260
    static let channelCardWidth: CGFloat = 168
}
