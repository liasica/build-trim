import SwiftUI

enum Tide {
    /// 从靛蓝到冰蓝，应用的主色
    static let colors = [0x4a3df6, 0x0a6cff, 0x2ea6ff, 0x86d3ff].map(color)

    /// 整排容器共用一条渐变，返回其中位于 `start`、宽为 `width` 的一段
    static func slice(start: Double, width: Double, total: Double) -> LinearGradient {
        LinearGradient(colors: colors, startPoint: UnitPoint(x: -start / width, y: 0.5), endPoint: UnitPoint(x: (total - start) / width, y: 0.5))
    }

    static func color(_ value: UInt32) -> Color {
        Color(.sRGB, red: Double(value >> 16) / 255, green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255)
    }
}

/// 窗口底色，供浮在上面的玻璃折射
struct Backdrop: View {
    @Environment(\.colorScheme) private var scheme
    /// 文字密集的界面加一层薄雾
    var haze = 0.0

    private static let light: [UInt32] = [
        0xeef3ff, 0xc9dcff, 0x9cc4ff, 0xc4d0ff,
        0xf6f9ff, 0xdfe9ff, 0xb9ccff, 0xa9d4ff,
        0xe2ebff, 0xf5f8ff, 0xd3e6ff, 0xd6d3ff,
        0xf3f6ff, 0xd5e4ff, 0xeef4ff, 0xbfdcff,
    ]
    private static let dark: [UInt32] = [
        0x0d1226, 0x14265c, 0x0f3f96, 0x2b2474,
        0x0a0e1c, 0x101a3a, 0x1c2a72, 0x0d3a80,
        0x111a3c, 0x0a0e1c, 0x10244f, 0x241f5e,
        0x0b0f1f, 0x122350, 0x0c1226, 0x113568,
    ]

    var body: some View {
        MeshGradient(width: 4, height: 4, points: [
            [0, 0], [0.3, 0], [0.7, 0], [1, 0],
            [0, 0.3], [0.38, 0.24], [0.62, 0.4], [1, 0.26],
            [0, 0.7], [0.26, 0.62], [0.72, 0.72], [1, 0.66],
            [0, 1], [0.34, 1], [0.66, 1], [1, 1],
        ], colors: (scheme == .dark ? Self.dark : Self.light).map(Tide.color))
        .overlay(Color(nsColor: .textBackgroundColor).opacity(haze))
        .ignoresSafeArea()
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
}

/// 语言标识
struct Emblem: View {
    @Environment(\.backgroundProminence) private var prominence
    @Environment(\.colorScheme) private var scheme
    let language: Language
    var size = 30.0

    var body: some View {
        Text(language.symbol)
            .font(.system(size: size * 0.42, weight: .bold, design: .rounded))
            .foregroundStyle(prominence == .increased ? Color.white : Tide.color(scheme == .dark ? 0x9ac6ff : 0x0a4fe0))
            .frame(width: size, height: size)
            .background(prominence == .increased ? Color.white.opacity(0.22) : Tide.color(0x2e86ff).opacity(scheme == .dark ? 0.24 : 0.14), in: .rect(cornerRadius: size * 0.3, style: .continuous))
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

    /// 内容中可点按的玻璃卡片，比 `floating(in:)` 更通透
    @ViewBuilder
    func pane(in shape: some InsettableShape) -> some View {
        if #available(macOS 26, *) {
            overlay { Rim(shape: shape).allowsHitTesting(false) }.glassEffect(.clear.interactive(), in: shape)
        } else {
            background(.ultraThinMaterial, in: shape).overlay { Rim(shape: shape).allowsHitTesting(false) }
        }
    }

    /// 内容滚动到工具栏下方时柔和淡出
    @ViewBuilder
    func softEdge() -> some View {
        if #available(macOS 26, *) { scrollEdgeEffectStyle(.soft, for: .top) } else { self }
    }

    /// 相邻的玻璃放在同一组中渲染
    @ViewBuilder
    func glassGroup() -> some View {
        if #available(macOS 26, *) { GlassEffectContainer(spacing: 0) { self } } else { self }
    }

    /// 每个界面唯一的主要操作
    @ViewBuilder
    func prominent() -> some View {
        if #available(macOS 26, *) { buttonStyle(.glassProminent) } else { buttonStyle(.borderedProminent) }
    }
}

/// 玻璃容器的边缘：上沿高光、下沿反光和内侧阴影
struct Rim<Shape: InsettableShape>: View {
    @Environment(\.colorScheme) private var scheme
    let shape: Shape

    var body: some View {
        let light = scheme == .dark ? 0.34 : 1
        shape.fill(.clear.shadow(.inner(color: .white.opacity(0.55 * light), radius: 5, y: 3)).shadow(.inner(color: .black.opacity(0.12), radius: 7, y: -4)))
        shape.strokeBorder(LinearGradient(colors: [0.95, 0.25, 0.7].map { .white.opacity($0 * light) }, startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.2)
    }
}
