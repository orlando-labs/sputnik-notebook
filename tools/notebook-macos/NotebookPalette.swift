import AppKit
import Observation
import SwiftUI

enum NotebookColorPreset: String, CaseIterable, Identifiable {
    case sputnik, system, espresso, seaGlass, syrah, charlock, lunar, oliveLeaf
    case persianPlum, tangerine, autumn, moss, blackberry, lavender, riverJade

    var id: String { rawValue }
    var title: String {
        switch self {
        case .sputnik: return "Sputnik · Default"
        case .system: return "System"
        case .espresso: return "Espresso & Coral"
        case .seaGlass: return "Sea Glass"
        case .syrah: return "Syrah & Blue Glow"
        case .charlock: return "Charlock"
        case .lunar: return "Lunar Silver"
        case .oliveLeaf: return "Olive Leaf"
        case .persianPlum: return "Persian Plum"
        case .tangerine: return "Tangerine & Teal"
        case .autumn: return "Autumn Ember"
        case .moss: return "Moss & Ivory"
        case .blackberry: return "Blackberry & Honey"
        case .lavender: return "Lavender Haze"
        case .riverJade: return "River Jade"
        }
    }

    /// Reference swatches: dark ink, accent, light paper, optional accents.
    /// Previews retain the exact HEX values from the supplied palettes.
    var swatches: [UInt32] {
        switch self {
        case .sputnik: return [0x2a2a35, 0xb98391, 0xe2e2da]
        case .system: return [] // Semantic system colors have no fixed HEX values.
        case .espresso: return [0x413333, 0xf2765e, 0xf5ebdd]
        case .seaGlass: return [0x303841, 0x76abae, 0xf5f5f5]
        case .syrah: return [0x6a282c, 0xb2d4dd, 0xe2eaeb]
        case .charlock: return [0x2e272a, 0xe5e790, 0xf3eee7]
        case .lunar: return [0x5b5875, 0xc7c9d8, 0xf2ebd3]
        case .oliveLeaf: return [0x31031f, 0x66693e, 0xfff8ed]
        case .persianPlum: return [0x130e0a, 0x701e1a, 0xe6dbc8, 0xaf312a, 0xd68c1a]
        case .tangerine: return [0x3fa7a3, 0xf28c28, 0xf5d7a1]
        case .autumn: return [0x2d4263, 0xc84b31, 0xecdbba]
        case .moss: return [0x41431b, 0xaeb784, 0xf3ebc8]
        case .blackberry: return [0x240a34, 0x891652, 0xffedd8, 0xeabe6c]
        case .lavender: return [0x17313e, 0xc5b0cd, 0xf3e2d4]
        case .riverJade: return [0x0b0909, 0x408175, 0xb5b9f0]
        }
    }

    var previewColors: [NSColor] {
        self == .system ? [.labelColor, .controlAccentColor, .windowBackgroundColor]
            : swatches.map(NotebookPalette.native)
    }
}

@Observable
private final class NotebookPaletteSelection {
    var preset: NotebookColorPreset = .sputnik
}

/// AppKit colors resolve the current preset at drawing time, including colors
/// already in text storage. SwiftUI observes selection and receives colors with
/// preset-specific identities. Neither path recreates editors or their Undo.
enum NotebookPalette {
    private static let selection = NotebookPaletteSelection()
    static var currentPreset: NotebookColorPreset { selection.preset }

    static func select(_ preset: NotebookColorPreset) {
        guard selection.preset != preset else { return }
        selection.preset = preset
        // A preset can change without a light/dark appearance change.
        func redraw(_ view: NSView) {
            view.needsDisplay = true
            if let text = view as? NSTextView, let storage = text.textStorage {
                text.layoutManager?.invalidateDisplay(forCharacterRange: NSRange(location: 0, length: storage.length))
            }
            view.subviews.forEach(redraw)
        }
        for window in NSApp?.windows ?? [] {
            if let root = window.contentView { redraw(root) }
        }
    }

    static func native(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: Double((hex >> 16) & 255) / 255,
                green: Double((hex >> 8) & 255) / 255,
                blue: Double(hex & 255) / 255, alpha: 1)
    }

    // Default UI and editor colors, mirrored by the web palette.
    private static let original: [String: (UInt32, UInt32)] = [
        "canvas": (0xe2e2da, 0x2a2a35), "sidebar": (0xdad1d2, 0x35313c),
        "surface": (0xedede6, 0x22222c), "editor": (0xfafaf6, 0x2c2c37),
        "rule": (0xbdbbc0, 0x4b4855), "ink": (0x2a2a35, 0xe2e2da),
        "slate": (0x4d4b55, 0xd1cdd5), "muted": (0x64616a, 0xb9b6c2),
        "accent": (0x86505f, 0xd3a2b0), "selection": (0xb98391, 0xb98391),
        "error": (0x9a4556, 0xe6a0af), "success": (0x54594d, 0xcacbb5),
        "category.layout": (0x7e4054, 0xd6a0b2), "category.controls": (0x87512c, 0xe4b587),
        "category.annotations": (0x596044, 0xc3c9a0), "category.services": (0x75516d, 0xc9a8c0),
        "syntax.keyword": (0x984660, 0xe2a0ba),
        "syntax.argument": (0x236d78, 0x93cbd4),
        "syntax.symbol": (0x76539d, 0xc6adeb),
        "syntax.call": (0x526574, 0xb4c0cc),
        "syntax.type": (0x465f99, 0xa7bdf0), "syntax.number": (0x94502c, 0xe9b183),
        "syntax.string": (0x4b7038, 0xb5d293), "syntax.comment": (0x6f687c, 0xaca2bb),
        "syntax.variable": (0x8a4b83, 0xd4a2d0), "syntax.operator": (0x55556b, 0xb9b8cf)
    ]

    private static let palettes: [NotebookColorPreset: [[String: UInt32]]] =
        Dictionary(uniqueKeysWithValues: NotebookColorPreset.allCases.filter { $0 != .system }.map { preset in
            (preset, [makeColors(preset, dark: false), makeColors(preset, dark: true)])
        })

    private static func adaptive(_ name: String, preset: NotebookColorPreset? = nil) -> NSColor {
        NSColor(name: NSColor.Name("Sputnik.\(preset?.rawValue ?? "current").\(name)")) { appearance in
            let preset = preset ?? selection.preset
            if preset == .system { return systemColor(name, in: appearance) }
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let role: String
            switch name {
            case "topBar", "sidebarSelection": role = "surface"
            case "textSelectionBackground": role = "selection"
            case "textSelectionForeground": role = "ink"
            case "caret": role = "accent"
            default: role = name
            }
            let color = native(palettes[preset]![dark ? 1 : 0][role]!)
            return name == "textSelectionBackground" ? color.withAlphaComponent(0.35) : color
        }
    }

    /// Resolve semantic AppKit colors in the requested appearance, including
    /// accessibility variants. Never cache their RGB values in a preset table.
    private static func systemColor(_ name: String, in appearance: NSAppearance) -> NSColor {
        let color: NSColor
        switch name {
        case "canvas", "sidebar", "topBar": color = .windowBackgroundColor
        case "surface": color = .controlBackgroundColor
        case "editor": color = .textBackgroundColor
        case "rule": color = .separatorColor
        case "ink": color = .labelColor
        case "slate", "muted": color = .secondaryLabelColor
        case "accent": color = .controlAccentColor
        case "selection", "textSelectionBackground": color = .selectedTextBackgroundColor
        case "textSelectionForeground": color = .selectedTextColor
        case "sidebarSelection": color = .unemphasizedSelectedContentBackgroundColor
        case "caret", "syntax.operator": color = .textColor
        case "error": color = .systemRed
        case "success", "category.annotations", "syntax.string": color = .systemGreen
        case "category.layout": color = .systemPink
        case "category.controls", "syntax.number": color = .systemOrange
        case "category.services", "syntax.type": color = .systemPurple
        case "syntax.keyword": color = .controlAccentColor
        case "syntax.comment", "syntax.call": color = .secondaryLabelColor
        case "syntax.variable": color = .systemTeal
        case "syntax.argument": color = .systemCyan
        case "syntax.symbol": color = .systemIndigo
        default: preconditionFailure("Unknown system color role: \(name)")
        }
        var resolved: NSColor!
        appearance.performAsCurrentDrawingAppearance {
            resolved = color.usingColorSpace(.sRGB)!
            if name.hasPrefix("syntax.") {
                let background = NSColor.textBackgroundColor.usingColorSpace(.sRGB)!
                let ink = NSColor.textColor.usingColorSpace(.sRGB)!
                // System accents are designed for controls. Syntax needs text
                // contrast, including when the user picks a light accent.
                func hex(_ color: NSColor) -> UInt32 {
                    let alpha = color.alphaComponent
                    let channels = zip([color.redComponent, color.greenComponent, color.blueComponent],
                                       [background.redComponent, background.greenComponent, background.blueComponent])
                    return channels.reduce(UInt32(0)) { value, pair in
                        (value << 8) | UInt32(((pair.0 * alpha + pair.1 * (1 - alpha)) * 255).rounded())
                    }
                }
                resolved = native(readable(hex(resolved), on: [hex(background)], toward: hex(ink)))
            }
        }
        return resolved
    }

    private static func color(_ name: String) -> Color {
        Color(nsColor: adaptive(name, preset: selection.preset))
    }

    private static func mix(_ a: UInt32, _ b: UInt32, _ amount: Double) -> UInt32 {
        [16, 8, 0].reduce(UInt32(0)) { value, shift in
            let a = Double((a >> shift) & 255), b = Double((b >> shift) & 255)
            return value | (UInt32((a + (b - a) * amount).rounded()) << shift)
        }
    }

    private static func luminance(_ hex: UInt32) -> Double {
        func linear(_ shift: Int) -> Double {
            let value = Double((hex >> shift) & 255) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(16) + 0.7152 * linear(8) + 0.0722 * linear(0)
    }

    private static func readable(_ candidate: UInt32, on backgrounds: [UInt32], toward ink: UInt32) -> UInt32 {
        for step in 0...100 {
            let result = mix(candidate, ink, Double(step) / 100)
            let value = luminance(result)
            if backgrounds.allSatisfy({ background in
                let other = luminance(background)
                return (max(value, other) + 0.05) / (min(value, other) + 0.05) >= 4.5
            }) { return result }
        }
        return ink
    }

    private static func makeColors(_ preset: NotebookColorPreset, dark: Bool) -> [String: UInt32] {
        if preset == .sputnik { return original.mapValues { dark ? $0.1 : $0.0 } }
        let swatches = preset.swatches
        let night = preset == .tangerine ? mix(swatches[0], 0, 0.70) : swatches[0]
        let accent = swatches[1], paper = swatches[2]
        // Large surfaces use a restrained tint over neutral paper/graphite.
        // Reference colors guide the mood; accents carry their stronger hues.
        let ink = dark ? mix(0xe5e5e2, paper, 0.12) : mix(0x2c2d32, night, 0.12)
        let canvas = mix(dark ? 0x26272b : 0xebebe8, dark ? night : paper, 0.14)
        // Navigation needs a distinct lightness, even with a restrained tint.
        let sidebar = mix(mix(canvas, accent, 0.025), ink, 0.12)
        let surface = mix(canvas, 0xffffff, dark ? 0.025 : 0.28)
        let editor = mix(canvas, 0xffffff, dark ? 0.035 : 0.78)
        let backgrounds = [canvas, sidebar, surface, editor]
        func text(_ value: UInt32) -> UInt32 { readable(value, on: backgrounds, toward: ink) }
        var colors: [String: UInt32] = [
            "canvas": canvas, "sidebar": sidebar, "surface": surface, "editor": editor,
            "rule": mix(canvas, ink, 0.28), "ink": text(ink),
            "slate": text(mix(ink, canvas, 0.12)), "muted": text(mix(ink, canvas, 0.28)),
            "accent": text(accent), "selection": accent
        ]
        // Keep token families distinct, with a small tint from each preset.
        // Syntax only needs contrast against the editor, preserving its hue.
        for (name, pair) in original where name.hasPrefix("syntax.") {
            let candidate = mix(dark ? pair.1 : pair.0, accent, 0.12)
            colors[name] = readable(candidate, on: [editor], toward: ink)
        }
        // Keep semantic category/error colors, adjusted for each new surface.
        for name in ["error", "success", "category.layout", "category.controls", "category.annotations", "category.services"] {
            let pair = original[name]!
            colors[name] = text(dark ? pair.1 : pair.0)
        }
        return colors
    }

    static let nightSky = Color(nsColor: native(0x2a2a35))
    static let foxglove = Color(nsColor: native(0xb98391))
    static let lilyWhite = Color(nsColor: native(0xe2e2da))
    static let nativeCanvas = adaptive("canvas")
    static let nativeSidebar = adaptive("sidebar")
    static let nativeSurface = adaptive("surface")
    static let nativeEditor = adaptive("editor")
    static let nativeRule = adaptive("rule")
    static let nativeInk = adaptive("ink")
    static let nativeSlate = adaptive("slate")
    static let nativeMuted = adaptive("muted")
    static let nativeAccent = adaptive("accent")
    static let nativeFoxglove = adaptive("selection")
    static let nativeCaret = adaptive("caret")
    static let nativeTextSelectionBackground = adaptive("textSelectionBackground")
    static let nativeTextSelectionForeground = adaptive("textSelectionForeground")
    static var canvas: Color { color("canvas") }
    static var sidebar: Color { color("sidebar") }
    static var sidebarSelection: Color { color("sidebarSelection") }
    static var sidebarSelectionOutline: Color { currentPreset == .sputnik || currentPreset == .system ? rule : sputnik }
    static var topBar: Color { color("topBar") }
    static var card: Color { color("surface") }
    static var cardSelected: Color { card }
    static var editor: Color { color("editor") }
    static var rule: Color { color("rule") }
    static var ink: Color { color("ink") }
    static var slate: Color { color("slate") }
    static var muted: Color { color("muted") }
    static var sputnik: Color { color("accent") }
    static var error: Color { color("error") }
    static var success: Color { color("success") }
    static var categoryLayout: Color { color("category.layout") }
    static var categoryControls: Color { color("category.controls") }
    static var categoryDisplay: Color { sputnik }
    static var categoryAnnotations: Color { color("category.annotations") }
    static var categoryServices: Color { color("category.services") }

    static func category(_ category: String) -> Color {
        switch category {
        case "Layout": return categoryLayout
        case "Controls": return categoryControls
        case "Annotations": return categoryAnnotations
        case "Services": return categoryServices
        default: return categoryDisplay
        }
    }

    static let syntaxKeyword = adaptive("syntax.keyword")
    static let syntaxArgument = adaptive("syntax.argument")
    static let syntaxSymbol = adaptive("syntax.symbol")
    static let syntaxCall = adaptive("syntax.call")
    static let syntaxType = adaptive("syntax.type")
    static let syntaxNumber = adaptive("syntax.number")
    static let syntaxString = adaptive("syntax.string")
    static let syntaxComment = adaptive("syntax.comment")
    static let syntaxVariable = adaptive("syntax.variable")
    static let syntaxOperator = adaptive("syntax.operator")
}
