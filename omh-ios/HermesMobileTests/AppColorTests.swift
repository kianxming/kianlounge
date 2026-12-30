import SwiftUI
import UIKit
import XCTest
@testable import HermesMobile

final class AppColorTests: XCTestCase {
    private let themed = ColorTheme.allCases.filter { $0 != .default }

    private func traits(isDark: Bool) -> UITraitCollection {
        UITraitCollection(userInterfaceStyle: isDark ? .dark : .light)
    }

    private func resolved(_ color: UIColor, isDark: Bool) -> UIColor {
        color.resolvedColor(with: traits(isDark: isDark))
    }

    func testOMHIsFirstAndUsedForEachUnselectedMode() {
        let defaults = UserDefaults.ephemeral()
        XCTAssertEqual(ColorTheme.allCases.first, .omh)
        let appearance = AppAppearanceSettings.stored(in: defaults)
        XCTAssertEqual(appearance.lightTheme, .omh)
        XCTAssertEqual(appearance.darkTheme, .omh)
        XCTAssertEqual(appearance, AppAppearance.default)

        defaults.set("default", forKey: AppAppearanceSettings.lightThemeKey)
        XCTAssertEqual(AppAppearanceSettings.stored(in: defaults).darkTheme, .omh)
        defaults.set("hermex", forKey: AppAppearanceSettings.darkThemeKey)
        let stored = AppAppearanceSettings.stored(in: defaults)
        XCTAssertEqual(stored.lightTheme, .default)
        XCTAssertEqual(stored.darkTheme, .hermex)
    }

    func testOMHPaletteInBothAppearances() {
        for isDark in [false, true] {
            let palette = ColorTheme.omh.palette(isDark: isDark)
            XCTAssertEqual(palette.canvas, UIColor(rgb: isDark ? 0x0B090D : 0xFFFFFF))
            XCTAssertEqual(palette.surface, UIColor(rgb: isDark ? 0x1B181E : 0xF7F5F8))
            XCTAssertEqual(palette.raised, UIColor(rgb: isDark ? 0x232026 : 0xF2EFF3))
            XCTAssertEqual(palette.groupedCanvas, UIColor(rgb: isDark ? 0x0B090D : 0xFFFFFF))
            XCTAssertEqual(palette.groupedSurface, UIColor(rgb: isDark ? 0x121014 : 0xF7F5F8))
            XCTAssertEqual(palette.groupedRaised, UIColor(rgb: isDark ? 0x1B181E : 0xFFFFFF))
            XCTAssertEqual(palette.text, UIColor(rgb: isDark ? 0xF3EFF4 : 0x19151B))
            XCTAssertEqual(palette.textSecondary, UIColor(rgb: isDark ? 0x9A929D : 0x605864))
            XCTAssertEqual(palette.textTertiary, UIColor(rgb: isDark ? 0x9A929D : 0x605864))
            XCTAssertEqual(palette.placeholder, UIColor(rgb: isDark ? 0x9A929D : 0x605864))
            XCTAssertEqual(palette.separator, UIColor(rgb: isDark ? 0x29252C : 0xE3DEE5))
            XCTAssertEqual(palette.separatorStrong, UIColor(rgb: isDark ? 0x3D3640 : 0xCBC4CF))
            XCTAssertEqual(palette.accent, UIColor(rgb: isDark ? 0xF07CC4 : 0xC4367F))
            XCTAssertEqual(palette.link, UIColor(rgb: isDark ? 0xB9B0FF : 0x5B4FD1))
            XCTAssertEqual(palette.code, UIColor(rgb: isDark ? 0x121014 : 0xF7F5F8))
            XCTAssertEqual(palette.inlineCode, UIColor(rgb: isDark ? 0x232026 : 0xE9E5EB))
            XCTAssertEqual(palette.userBubble, UIColor(rgb: isDark ? 0x3C2A3B : 0xF3DCEA))
            XCTAssertEqual(palette.answerBubble, UIColor(rgb: isDark ? 0x1D1A20 : 0xF2F0F4))
            XCTAssertEqual(palette.success, UIColor(rgb: isDark ? 0x7FD6A4 : 0x17743F))
            XCTAssertEqual(palette.warning, UIColor(rgb: isDark ? 0xE9A23B : 0x94570A))
            XCTAssertEqual(palette.danger, UIColor(rgb: isDark ? 0xF08A8A : 0xC0392B))
        }
    }

    func testEveryThemeMeetsTheContrastFloor() {
        for theme in themed {
            for isDark in [false, true] {
                let palette = theme.palette(isDark: isDark)
                let statusColors: [(UIColor, String)] = theme == .omh ? [
                    (palette.success, "success"), (palette.warning, "warning"),
                    (palette.danger, "danger"), (palette.link, "link")
                ] : []
                if theme == .omh {
                    for bubble in [palette.userBubble, palette.answerBubble] {
                        XCTAssertGreaterThanOrEqual(ColorContrast.ratio(palette.text, bubble), ColorContrast.minimum)
                    }
                }
                for (background, backgroundName) in [(palette.canvas, "canvas"), (palette.surface, "surface"), (palette.code, "code")] {
                    for (foreground, foregroundName) in [
                        (palette.text, "text"), (palette.textSecondary, "secondary"), (palette.textTertiary, "tertiary"),
                        (palette.placeholder, "placeholder"), (palette.accent, "accent")
                    ] + statusColors {
                        let ratio = ColorContrast.ratio(foreground, background)
                        XCTAssertGreaterThanOrEqual(
                            ratio, ColorContrast.minimum,
                            "\(theme) dark=\(isDark): \(foregroundName) on \(backgroundName) is \(ratio)"
                        )
                    }
                }
                XCTAssertGreaterThanOrEqual(ColorContrast.ratio(palette.onAccent, palette.accent), ColorContrast.minimum, "\(theme) dark=\(isDark)")
            }
        }
    }

    func testAnyAccentPickIsMovedToMeetTheFloor() throws {
        for hex in ["#FFFFFF", "#000000", "#808080"] {
            for theme in ColorTheme.allCases {
                let appearance = AppAppearance(lightTheme: theme, darkTheme: theme, accentHex: hex)
                for isDark in [false, true] {
                    let palette = appearance.palette(isDark: isDark)
                    let accent = resolved(palette.accent, isDark: isDark)
                    for background in [palette.canvas, palette.surface, palette.groupedCanvas, palette.groupedSurface] {
                        XCTAssertGreaterThanOrEqual(
                            ColorContrast.ratio(accent, resolved(background, isDark: isDark)),
                            ColorContrast.minimum,
                            "\(hex) on \(theme) dark=\(isDark)"
                        )
                    }
                    XCTAssertGreaterThanOrEqual(ColorContrast.ratio(palette.onAccent, accent), ColorContrast.minimum)
                }
            }
        }
    }

    func testStatusWordsMeetTheContrastFloorInEveryTheme() {
        for theme in ColorTheme.allCases {
            let appearance = AppAppearance(lightTheme: theme, darkTheme: theme, accentHex: nil)
            for isDark in [false, true] {
                let traits = UITraitCollection {
                    $0[AppAppearanceTrait.self] = appearance
                    $0.userInterfaceStyle = isDark ? .dark : .light
                }
                for tone in [OMHStatus.Tone.active, .waiting, .failed, .done, .neutral] {
                    let word = UIColor(tone.wordColor).resolvedColor(with: traits)
                    let expected = theme == .omh ? UIColor(tone.color) : UIColor.appText
                    XCTAssertEqual(word, expected.resolvedColor(with: traits))
                    for background in [UIColor.appCanvas, .appSurface, .appCode] {
                        XCTAssertGreaterThanOrEqual(ColorContrast.ratio(word, background.resolvedColor(with: traits)), ColorContrast.minimum)
                    }
                }
            }
        }
    }

    func testTokensFollowTheThemeForTheirMode() {
        let appearance = AppAppearance(lightTheme: .paper, darkTheme: .midnight, accentHex: nil)
        let light = UITraitCollection { $0[AppAppearanceTrait.self] = appearance; $0.userInterfaceStyle = .light }
        let dark = UITraitCollection { $0[AppAppearanceTrait.self] = appearance; $0.userInterfaceStyle = .dark }
        XCTAssertEqual(UIColor.appCanvas.resolvedColor(with: light), UIColor(rgb: 0xF8F4EC))
        XCTAssertEqual(UIColor.appCanvas.resolvedColor(with: dark), UIColor(rgb: 0x05071C))
    }

    func testEachModeReadsItsStoredThemeAndAnUnknownOneFallsBackToOMH() throws {
        let defaults = UserDefaults.ephemeral()
        defaults.set("removed-theme", forKey: AppAppearanceSettings.lightThemeKey)
        defaults.set("paper", forKey: AppAppearanceSettings.darkThemeKey)
        let stored = AppAppearanceSettings.stored(in: defaults)
        XCTAssertEqual(stored.lightTheme, .omh)
        XCTAssertEqual(stored.darkTheme, .paper)
    }

    func testPrimaryActionsUseTheAccentWithAReadableLabel() {
        let tint = PrimaryActionTintSettings.colors(accentHex: "#30B8C4", serverHex: "#FFD700")
        let appearance = AppAppearance(lightTheme: .default, darkTheme: .default, accentHex: "#30B8C4")
        for isDark in [false, true] {
            let traits = UITraitCollection { $0[AppAppearanceTrait.self] = appearance; $0.userInterfaceStyle = isDark ? .dark : .light }
            let fill = UIColor(tint.fill).resolvedColor(with: traits)
            XCTAssertEqual(fill, appearance.palette(isDark: isDark).accent)
            XCTAssertGreaterThanOrEqual(ColorContrast.ratio(UIColor(tint.label).resolvedColor(with: traits), fill), ColorContrast.minimum)
        }
    }

    func testPrimaryActionsUseTheServerColorWithNoAccent() {
        XCTAssertEqual(PrimaryActionTintSettings.colors(accentHex: nil, serverHex: "#5B7CFF").fill, HeaderLogoColor.color(for: "#5B7CFF"))
    }
}
