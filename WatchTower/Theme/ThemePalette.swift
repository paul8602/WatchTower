import SwiftUI

struct ThemePalette {
    let background: Color
    let card: Color
    let cardElevated: Color
    let primaryText: Color
    let secondaryText: Color
    let tertiaryText: Color
    let separator: Color
    let ringTrack: Color
    let tabBar: Color
    let accent: Color
    let appMemory: Color
    let wiredMemory: Color
    let compressedMemory: Color
    let availableMemory: Color
    let warning: Color
    let success: Color

    static func resolve(_ scheme: ColorScheme) -> ThemePalette {
        scheme == .dark ? .dark : .light
    }

    static let dark = ThemePalette(
        background: Color(red: 0.043, green: 0.043, blue: 0.051),
        card: Color(red: 0.110, green: 0.110, blue: 0.118),
        cardElevated: Color(red: 0.145, green: 0.145, blue: 0.157),
        primaryText: Color.white,
        secondaryText: Color(red: 0.557, green: 0.557, blue: 0.576),
        tertiaryText: Color(red: 0.388, green: 0.388, blue: 0.400),
        separator: Color.white.opacity(0.08),
        ringTrack: Color(red: 0.227, green: 0.227, blue: 0.235),
        tabBar: Color(red: 0.090, green: 0.090, blue: 0.098),
        accent: Color(red: 0.039, green: 0.518, blue: 1.000),
        appMemory: Color(red: 0.039, green: 0.518, blue: 1.000),
        wiredMemory: Color(red: 0.204, green: 0.780, blue: 0.349),
        compressedMemory: Color(red: 1.000, green: 0.800, blue: 0.000),
        availableMemory: Color(red: 0.557, green: 0.557, blue: 0.576),
        warning: Color(red: 1.000, green: 0.624, blue: 0.039),
        success: Color(red: 0.204, green: 0.780, blue: 0.349)
    )

    static let light = ThemePalette(
        background: Color(red: 0.949, green: 0.949, blue: 0.969),
        card: Color.white,
        cardElevated: Color(red: 0.973, green: 0.973, blue: 0.980),
        primaryText: Color(red: 0.110, green: 0.110, blue: 0.118),
        secondaryText: Color(red: 0.431, green: 0.431, blue: 0.451),
        tertiaryText: Color(red: 0.557, green: 0.557, blue: 0.576),
        separator: Color.black.opacity(0.08),
        ringTrack: Color(red: 0.898, green: 0.898, blue: 0.918),
        tabBar: Color(red: 0.925, green: 0.925, blue: 0.937),
        accent: Color(red: 0.000, green: 0.478, blue: 1.000),
        appMemory: Color(red: 0.000, green: 0.478, blue: 1.000),
        wiredMemory: Color(red: 0.196, green: 0.718, blue: 0.325),
        compressedMemory: Color(red: 0.961, green: 0.651, blue: 0.137),
        availableMemory: Color(red: 0.557, green: 0.557, blue: 0.576),
        warning: Color(red: 0.961, green: 0.522, blue: 0.000),
        success: Color(red: 0.196, green: 0.718, blue: 0.325)
    )
}

private struct ThemePaletteKey: EnvironmentKey {
    static let defaultValue = ThemePalette.dark
}

extension EnvironmentValues {
    var palette: ThemePalette {
        get { self[ThemePaletteKey.self] }
        set { self[ThemePaletteKey.self] = newValue }
    }
}

struct ThemeAwareModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .environment(\.palette, ThemePalette.resolve(colorScheme))
    }
}

extension View {
    func themeAware() -> some View {
        modifier(ThemeAwareModifier())
    }
}
