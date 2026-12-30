import SwiftUI

/// 彩色底上的次要文字
private let detail = Color.primary.opacity(0.74)

struct OverviewView: View {
    @Environment(Model.self) private var model
    @State private var focused: Language?

    var body: some View {
        let shares = model.shares
        Group {
            if !shares.isEmpty {
                content(shares)
            } else if model.isScanning {
                ProgressView("正在扫描").controlSize(.large).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView {
                    Label("没有找到构建产物", systemImage: "drop")
                } description: {
                    Text("监听目录：\(model.options.roots.formatted())")
                } actions: {
                    SettingsLink { Text("更改监听目录…") }
                }
            }
        }
        .navigationTitle("概览")
        .navigationSubtitle(model.status)
    }

    private func content(_ shares: [Model.Share]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 40) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("可清理").font(.title3).foregroundStyle(detail)
                    Amount(value: model.reclaimable)
                    Text("共占用 \(model.total.size)，\(model.artifacts.count) 个目录").foregroundStyle(detail)
                }
                VStack(alignment: .leading, spacing: 12) {
                    Vessels(shares: shares, focused: $focused) { model.page = .language($0) }
                    Text("宽度为占用空间，液面高度为其中可清理的比例").font(.callout).foregroundStyle(detail)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 258), spacing: 12, alignment: .leading)], spacing: 12) {
                    ForEach(shares) { ShareRow(share: $0, focused: $focused) }
                }
                .glassGroup()
                HStack(alignment: .top, spacing: 44) {
                    recentRecords
                    recentChanges
                }
            }
            .padding(.horizontal, 36)
            .padding(.top, 12)
            .padding(.bottom, 40)
            .frame(maxWidth: 1040, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .softEdge()
    }

    private var recentRecords: some View {
        Recent(title: "最近清理", note: model.freed > 0 ? "近 30 天释放 \(model.freed.size)" : nil) {
            if model.log.isEmpty { Text("没有清理记录").foregroundStyle(detail) }
            ForEach(model.log.prefix(5)) { record in
                HStack(spacing: 10) {
                    Emblem(language: record.language, size: 24)
                    Text(record.title).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 8)
                    Text(record.result == .cleaned ? record.freed.size : record.result.title).monospacedDigit()
                    Ago(date: record.date).foregroundStyle(detail)
                }
            }
        }
    }

    private var recentChanges: some View {
        Recent(title: "最近变动", note: nil) {
            if model.snapshot.changes.isEmpty { Text("启动后还没有项目发生变动").foregroundStyle(detail) }
            ForEach(model.snapshot.changes.prefix(5)) { change in
                HStack(spacing: 10) {
                    Text(change.project).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 8)
                    Ago(date: change.date).foregroundStyle(detail)
                }
                .frame(height: 24)
            }
        }
    }
}

private struct Recent<Content: View>: View {
    let title: String
    let note: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.title3.weight(.semibold))
                Spacer()
                if let note { Text(note).foregroundStyle(detail) }
            }
            .padding(.bottom, 4)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ShareRow: View {
    @Environment(Model.self) private var model
    @Environment(\.colorScheme) private var scheme
    let share: Model.Share
    @Binding var focused: Language?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        Button { model.page = .language(share.language) } label: {
            HStack(spacing: 12) {
                Emblem(language: share.language)
                VStack(alignment: .leading, spacing: 1) {
                    Text(share.language.name).lineLimit(1)
                    Text("\(share.count) 个目录").font(.callout).foregroundStyle(detail)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(share.size.size)
                    Text(share.reclaimable > 0 ? "可清理 \(share.reclaimable.size)" : "无可清理").font(.callout).foregroundStyle(detail)
                }
                .monospacedDigit()
                .fixedSize()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .background(.white.opacity(scheme == .dark ? (focused == share.language ? 0.14 : 0.05) : (focused == share.language ? 0.75 : 0.42)), in: shape)
            .contentShape(.rect)
            .pane(in: shape)
        }
        .buttonStyle(.plain)
        .onHover { if $0 { focused = share.language } else if focused == share.language { focused = nil } }
        .accessibilityElement(children: .combine)
    }
}

/// 各语言的占用与可清理空间
///
/// 整排容器共用一条渐变。每种语言是一个容器，宽度对应占用空间，液面高度对应可清理的比例，液体面积即可清理的空间。
/// 读数是浮在液面上的一块玻璃，移到指针所指的语言，没有指向时停在占用最多的语言上
private struct Vessels: View {
    @Environment(\.accessibilityReduceMotion) private var isStill
    @Environment(\.colorScheme) private var scheme
    let shares: [Model.Share]
    @Binding var focused: Language?
    let open: (Language) -> Void
    @State private var level = 0.0
    @State private var readout = 0.0

    private let gap = 8.0
    private let narrowest = 12.0
    private let height = 176.0

    var body: some View {
        GeometryReader { area in
            let widths = widths(in: area.size.width)
            let starts = widths.indices.map { widths[..<$0].reduce(0, +) + gap * Double($0) }
            ZStack(alignment: .topLeading) {
                ForEach(Array(shares.enumerated()), id: \.element.id) { index, share in
                    vessel(share, start: starts[index], width: widths[index], total: area.size.width)
                        .offset(x: starts[index])
                }
                if let index = shares.firstIndex(where: { $0.language == focused }) ?? shares.indices.first {
                    let center = starts[index] + widths[index] / 2
                    let surface = height * (1 - proportion(shares[index]) * level)
                    reading(shares[index])
                        .onGeometryChange(for: Double.self) { $0.size.width } action: { readout = $0 }
                        .offset(x: min(max(center - readout / 2, 12), area.size.width - readout - 12), y: min(max(surface - 26, 12), height - 64))
                        .animation(isStill ? nil : .spring(response: 0.42, dampingFraction: 0.78), value: index)
                }
            }
        }
        .frame(height: height)
        .onAppear { withAnimation(isStill ? nil : .spring(response: 1.1, dampingFraction: 0.72)) { level = 1 } }
        .accessibilityHidden(true)
    }

    private func vessel(_ share: Model.Share, start: Double, width: Double, total: Double) -> some View {
        let shape = RoundedRectangle(cornerRadius: min(26, width / 2), style: .continuous)
        let isDimmed = focused != nil && focused != share.language
        return ZStack {
            Rectangle().fill(.white.opacity(scheme == .dark ? 0.06 : 0.4))
            Tide.slice(start: start, width: width, total: total).opacity(0.12)
            Liquid(level: proportion(share) * level, start: start, total: total)
        }
        .frame(width: width, height: height)
        .clipShape(shape)
        .overlay { Rim(shape: shape) }
        .shadow(color: Tide.color(0x0a3cff).opacity(0.14), radius: 12, y: 7)
        .contentShape(shape)
        .opacity(isDimmed ? 0.5 : 1)
        .animation(.easeOut(duration: 0.16), value: isDimmed)
        .onHover { if $0 { focused = share.language } else if focused == share.language { focused = nil } }
        .onTapGesture { open(share.language) }
    }

    private func reading(_ share: Model.Share) -> some View {
        HStack(spacing: 10) {
            Text(share.language.name).fontWeight(.semibold)
            Text(share.size.size)
            Text(share.reclaimable > 0 ? "可清理 \(share.reclaimable.size)" : "无可清理").foregroundStyle(detail)
        }
        .font(.title3)
        .monospacedDigit()
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 20)
        .frame(height: 52)
        .floating(in: .capsule)
        .allowsHitTesting(false)
    }

    private func proportion(_ share: Model.Share) -> Double { Double(share.reclaimable) / Double(max(share.size, 1)) }

    /// 占用很小的语言取最小宽度，其余按比例分配
    private func widths(in total: Double) -> [Double] {
        let sum = Double(max(shares.reduce(0) { $0 + $1.size }, 1))
        let space = max(total - gap * Double(shares.count - 1), 1)
        let small = shares.filter { Double($0.size) / sum * space < narrowest }
        let rest = max(sum - Double(small.reduce(0) { $0 + $1.size }), 1)
        let room = max(space - narrowest * Double(small.count), 1)
        return shares.map { share in
            Double(share.size) / sum * space < narrowest ? narrowest : Double(share.size) / rest * room
        }
    }
}
