import SwiftUI

extension Color {
    static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let value = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: Double(value >> 16) / 255, green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255, alpha: 1)
        })
    }
}

extension Language {
    /// 两个字符的缩写
    var symbol: String {
        switch self {
        case .rust: "Rs"
        case .go: "Go"
        case .node: "Js"
        case .dart: "Da"
        case .jvm: "Jv"
        case .swift: "Sw"
        case .python: "Py"
        case .dotnet: "C#"
        case .php: "Ph"
        case .cpp: "C+"
        case .zig: "Zg"
        case .beam: "Ex"
        }
    }

    /// 依次为浅色与深色外观下的文字色、浅色与深色外观下的填充色，明度统一，只有色相不同
    private var palette: (UInt32, UInt32, UInt32, UInt32) {
        switch self {
        case .rust: (0x984929, 0xf5a88b, 0xd6734c, 0xdf825e)
        case .go: (0x007083, 0x69cee6, 0x00a4bf, 0x06b1ce)
        case .node: (0x26753e, 0x8ed09c, 0x4ba964, 0x60b474)
        case .dart: (0x1868a0, 0x86c5fa, 0x3d99df, 0x54a6e7)
        case .jvm: (0x99444e, 0xf7a3a9, 0xd86c77, 0xe17c85)
        case .swift: (0x915006, 0xeeae7b, 0xcd7c2d, 0xd78a46)
        case .python: (0x786000, 0xd5bc70, 0xb08e00, 0xba9b32)
        case .dotnet: (0x735097, 0xcdaef2, 0xa67bd4, 0xb189dd)
        case .php: (0x5a59a2, 0xb3b6fd, 0x8686e2, 0x9294ea)
        case .cpp: (0x3e61a4, 0x9bbeff, 0x6490e4, 0x739dec)
        case .zig: (0x865900, 0xe4b572, 0xc28412, 0xcb9238)
        case .beam: (0x8a477d, 0xe6a5d7, 0xc470b3, 0xce7fbd)
        }
    }

    var ink: Color { .adaptive(palette.0, palette.1) }
    var fill: Color { .adaptive(palette.2, palette.3) }
}

/// 语言标识
struct Emblem: View {
    let language: Language
    var size = 30.0

    var body: some View {
        Text(language.symbol)
            .font(.system(size: size * 0.42, weight: .bold, design: .rounded))
            .foregroundStyle(language.ink)
            .frame(width: size, height: size)
            .background(language.fill.opacity(0.18), in: .rect(cornerRadius: size * 0.3, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// 数值与单位分开排版的大号容量
struct Amount: View {
    let value: Int64
    var size = 56.0

    var body: some View {
        let parts = value.size.split(whereSeparator: \.isWhitespace)
        HStack(alignment: .firstTextBaseline, spacing: size * 0.12) {
            Text(parts.first ?? "0")
                .font(.system(size: size, weight: .semibold, design: .rounded))
                .contentTransition(.numericText(value: Double(value)))
            Text(parts.dropFirst().joined(separator: " "))
                .font(.system(size: size * 0.46, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
        }
        .monospacedDigit()
        .lineLimit(1)
        .animation(.smooth(duration: 0.35), value: value)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(value.size)
    }
}

/// 相对时间，窗口打开期间每分钟更新
struct Ago: View {
    let date: Date

    var body: some View {
        TimelineView(.everyMinute) { _ in
            Text(date > Date() - 60 ? "刚刚" : date.formatted(.relative(presentation: .named)))
        }
    }
}

extension View {
    /// 浮在内容之上的操作层，macOS 26 起为液态玻璃
    @ViewBuilder
    func floating(in shape: some InsettableShape) -> some View {
        if #available(macOS 26, *) {
            glassEffect(.regular.interactive(), in: shape)
        } else {
            background(.regularMaterial, in: shape)
                .overlay(shape.strokeBorder(.separator))
                .shadow(color: .black.opacity(0.14), radius: 10, y: 3)
        }
    }

    /// 每个界面唯一的主要操作
    @ViewBuilder
    func prominent() -> some View {
        if #available(macOS 26, *) { buttonStyle(.glassProminent) } else { buttonStyle(.borderedProminent) }
    }
}
