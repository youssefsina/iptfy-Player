import AppKit
import SwiftUI
import Testing
@testable import Streamly

/// Phase 4 design system: tokens, contrast, grid adaptation, library
/// listing, settings persistence and launch options.
@MainActor
struct DesignSystemTests {
    // MARK: Tokens

    @Test func spacingScaleIsTheDocumentedScale() {
        #expect(AppSpacing.scale == [4, 8, 12, 16, 20, 24, 32, 40, 48])
        #expect(AppSpacing.scale == AppSpacing.scale.sorted())
        #expect(AppSpacing.page == 24)
    }

    @Test func radiiAreOrdered() {
        #expect(AppRadius.badge < AppRadius.control)
        #expect(AppRadius.control <= AppRadius.poster)
        #expect(AppRadius.poster < AppRadius.card)
        #expect(AppRadius.card < AppRadius.panel)
        #expect(AppRadius.panel < AppRadius.dialog)
        #expect(AppRadius.video == 0)
    }

    @Test func motionStaysWithinTheBudgetAndHonorsReduceMotion() {
        for duration in [AppMotion.hoverDuration, AppMotion.standardDuration, AppMotion.fadeDuration] {
            #expect(duration >= 0.12 && duration <= 0.25)
        }
        #expect(AppMotion.animation(AppMotion.standard, reduceMotion: true) == nil)
        #expect(AppMotion.animation(AppMotion.standard, reduceMotion: false) != nil)
    }

    @Test func sidebarWidthIsInTheRecommendedRange() {
        #expect(AppLayout.sidebarWidth.ideal >= 200 && AppLayout.sidebarWidth.ideal <= 240)
        #expect(AppLayout.sidebarWidth.min < AppLayout.sidebarWidth.ideal)
        #expect(AppLayout.sidebarWidth.ideal < AppLayout.sidebarWidth.max)
        #expect(AppLayout.minimumWindow.width <= 960 && AppLayout.minimumWindow.height <= 600)
        #expect(abs(AppLayout.posterAspect - 2.0 / 3.0) < 0.0001)
    }

    // MARK: Contrast (WCAG 2 relative luminance)

    private func resolved(_ color: Color, dark: Bool) -> NSColor {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)!
        var result = NSColor.black
        appearance.performAsCurrentDrawingAppearance {
            result = NSColor(color).usingColorSpace(.sRGB) ?? .black
        }
        return result
    }

    private func luminance(_ c: NSColor) -> Double {
        func channel(_ v: CGFloat) -> Double {
            let v = Double(v)
            return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(c.redComponent) + 0.7152 * channel(c.greenComponent) + 0.0722 * channel(c.blueComponent)
    }

    private func contrast(_ a: Color, _ b: Color, dark: Bool) -> Double {
        let la = luminance(resolved(a, dark: dark)), lb = luminance(resolved(b, dark: dark))
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    @Test(arguments: [true, false])
    func textMeetsContrastOnEverySurface(dark: Bool) {
        for surface in [AppColors.background, AppColors.sidebar, AppColors.surface, AppColors.elevated] {
            #expect(contrast(AppColors.textPrimary, surface, dark: dark) >= 7, "primary text AAA")
            #expect(contrast(AppColors.textSecondary, surface, dark: dark) >= 4.5, "secondary text AA")
        }
        #expect(contrast(AppColors.onAccent, AppColors.accent, dark: dark) >= 4.5, "button label on accent")
    }

    @Test func appearancesDiffer() {
        #expect(luminance(resolved(AppColors.background, dark: true)) < 0.02)
        #expect(luminance(resolved(AppColors.background, dark: false)) > 0.85)
    }

    // MARK: Poster grid

    @Test func posterGridAdaptsToWidthAndSize() {
        var previous = 0
        for width in [560.0, 760, 1000, 1300, 1700, 2300] {
            let count = PosterGrid.count(for: width, size: .medium)
            #expect(count >= previous, "more columns as the window grows")
            previous = count
        }
        #expect(PosterGrid.count(for: 300) == 2, "never fewer than two columns")
        #expect(PosterGrid.count(for: 1300, size: .small) > PosterGrid.count(for: 1300, size: .large))
        // Each column stays within the 130–190 pt poster range at a typical width.
        for size in PosterSize.allCases {
            let width: CGFloat = 1100
            let count = CGFloat(PosterGrid.count(for: width, size: size))
            let column = (width - AppSpacing.page * 2 - PosterGrid.spacing * (count - 1)) / count
            #expect(column >= size.minimumWidth && column < size.minimumWidth * 1.35 + 1)
        }
        #expect(PosterGrid.columns(for: 1300).count == PosterGrid.count(for: 1300))
    }

    @Test func posterSizesAreOrdered() {
        #expect(PosterSize.small.minimumWidth < PosterSize.medium.minimumWidth)
        #expect(PosterSize.medium.minimumWidth < PosterSize.large.minimumWidth)
        #expect(PosterSize.small.minimumWidth >= 120 && PosterSize.large.minimumWidth <= 190)
    }

    // MARK: Settings persistence

    @Test func appearanceSettingsPersist() {
        let suite = "dev.streamly.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        #expect(settings.posterSize == .medium)
        #expect(settings.reduceMotion == false)
        #expect(settings.appearance == .system)
        settings.posterSize = .large
        settings.reduceMotion = true
        settings.appearance = .light
        settings.liveCategoriesHidden = true
        settings.liveChannelsHidden = true
        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.posterSize == .large)
        #expect(reloaded.reduceMotion)
        #expect(reloaded.appearance == .light)
        #expect(reloaded.liveCategoriesHidden)
        #expect(reloaded.liveChannelsHidden)
    }

    @Test func invalidStoredValuesFallBackToDefaults() {
        let suite = "dev.streamly.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("huge", forKey: "posterSize")
        defaults.set("sepia", forKey: "appearance")
        let settings = AppSettings(defaults: defaults)
        #expect(settings.posterSize == .medium)
        #expect(settings.appearance == .system)
    }

    @Test func appearanceMapsToColorScheme() {
        #expect(AppearancePreference.system.colorScheme == nil)
        #expect(AppearancePreference.dark.colorScheme == .dark)
        #expect(AppearancePreference.light.colorScheme == .light)
    }

    // MARK: Library listing (filters and sorting)

    private func entry(_ key: String, _ kind: LibraryItemKind, _ title: String, ago: TimeInterval) -> LibraryEntry {
        LibraryEntry(playlistID: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, key: key, kind: kind,
                     title: title, subtitle: nil, artworkURL: nil, date: Date(timeIntervalSince1970: 1_000_000 - ago))
    }

    @Test func libraryFiltersAndSorts() {
        let entries = [
            entry("x:1", .channel, "Zeta News", ago: 50),
            entry("m:1", .movie, "Alpha", ago: 10),
            entry("s:1", .series, "Été", ago: 30),
            entry("e:1", .episode, "Beta Episode", ago: 5),
        ]
        #expect(LibraryListing.entries(entries, filter: .all, sort: .recent).map(\.key) == ["e:1", "m:1", "s:1", "x:1"])
        #expect(LibraryListing.entries(entries, filter: .live, sort: .recent).map(\.key) == ["x:1"])
        #expect(LibraryListing.entries(entries, filter: .movies, sort: .recent).map(\.key) == ["m:1"])
        #expect(LibraryListing.entries(entries, filter: .series, sort: .recent).map(\.key) == ["e:1", "s:1"])
        #expect(LibraryListing.entries(entries, filter: .all, sort: .title).map(\.title) == ["Alpha", "Beta Episode", "Été", "Zeta News"])
    }

    @Test func availableFiltersOnlyOfferKindsPresent() {
        #expect(LibraryListing.availableFilters(for: [.movie, .episode], allowsLive: false) == [.all, .movies, .series])
        #expect(LibraryListing.availableFilters(for: [.channel]) == [.all, .live])
        #expect(LibraryListing.availableFilters(for: [.channel], allowsLive: false) == [.all])
    }

    // MARK: Account text

    @Test func remainingTimeIsHumanReadable() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        func text(_ seconds: TimeInterval) -> String {
            XtreamAccountDetailsView.remainingText(until: now.addingTimeInterval(seconds), now: now, calendar: calendar)
        }
        #expect(text(-10) == "Expired")
        #expect(text(3 * 3600) == "3 hours")
        #expect(text(86_400 * 5) == "5 days")
        #expect(text(86_400 * 100).hasSuffix("months"))
        #expect(text(86_400 * 365 * 73) == "More than 72 years" || text(86_400 * 365 * 73) == "More than 73 years")
        #expect(!text(86_400 * 365 * 73).contains("days"), "no '26685 days'")
    }

    // MARK: Launch options

    @Test func windowSizeArgumentParsing() {
        #expect(LaunchOptions.parseSize("1280x780") == CGSize(width: 1280, height: 780))
        #expect(LaunchOptions.parseSize("2560X1440") == CGSize(width: 2560, height: 1440))
        #expect(LaunchOptions.parseSize("12x12") == nil)
        #expect(LaunchOptions.parseSize("wide") == nil)
        #expect(LaunchOptions.parseSize("1280x780x2") == nil)
    }
}
