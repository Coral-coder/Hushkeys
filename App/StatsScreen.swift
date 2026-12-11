import Charts
import SwiftUI

/// Typing stats: a word cloud, headline numbers, charts and a 12-week heatmap. Read from the file the keyboard
/// keeps in the App Group; everything stays on this iPhone.
struct StatsScreen: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var stats: TypingStats.Snapshot?
    @State private var confirmReset = false
    @AppStorage("statsHideFillerWords") private var hideFiller = true

    private var dark: Bool { scheme == .dark }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                privacyHeader
                NavigationLink {
                    KeyboardMapsScreen()
                } label: {
                    HStack {
                        Label("Keyboard heat map and calibration", systemImage: "flame.fill")
                            .font(.headline)
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    }
                    .modifier(GlassCard(dark: dark))
                }
                .buttonStyle(.plain)
                if let s = stats {
                    if s.isEmpty {
                        emptyCard
                    } else {
                        cloudCard(s)
                        headline(s)
                        hourCard(s)
                        weekdayCard(s)
                        monthCard(s)
                        heatmapCard(s)
                    }
                }
                resetButton
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background { SpaceBackdrop(dark: dark).ignoresSafeArea() }
        .navigationTitle("Typing Stats")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { reload() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { reload() }
        }
        .confirmationDialog("Reset all typing stats?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Reset stats", role: .destructive) {
                TypingStats.shared.reset()
                reload()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This clears your word cloud, charts, streaks and WPM on this iPhone. It can't be undone.")
        }
    }

    private func reload() {
        stats = TypingStats.shared.snapshot()
    }

    // MARK: Privacy

    private var privacyHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Stored only on this iPhone", systemImage: "lock.fill")
                .font(.headline)
            Text("Nothing here is sent anywhere. Password fields are never counted, and numbers, emails and links are left out of the word list.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .modifier(GlassCard(dark: dark))
    }

    private var emptyCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("No typing yet", systemImage: "sparkles")
                .font(.title3.weight(.semibold))
            Text("Type or dictate with the Hushkeys keyboard and your word cloud, speed and streaks build up here.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .modifier(GlassCard(dark: dark))
    }

    // MARK: Word cloud

    private func cloudCard(_ s: TypingStats.Snapshot) -> some View {
        let top = s.topWords(60, hidingFiller: hideFiller)
        let maxCount = top.first?.count ?? 1
        let minCount = top.last?.count ?? 1
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Your words")
                    .font(.title3.weight(.semibold))
                Spacer()
                Toggle("Hide filler", isOn: $hideFiller)
                    .toggleStyle(.button)
                    .font(.caption)
            }
            if top.isEmpty {
                Text("Words you type show up here.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                CloudLayout(spacing: 10, lineSpacing: 2) {
                    ForEach(Self.cloudOrder(top)) { w in
                        cloudWord(w, min: minCount, max: maxCount)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
        }
        .modifier(GlassCard(dark: dark))
    }

    private func cloudWord(_ w: TypingStats.Snapshot.Word, min: Int, max: Int) -> some View {
        let t: Double
        if max > min {
            t = (Double(w.count - min) / Double(max - min)).squareRoot()
        } else {
            t = 1
        }
        let size = 13 + 31 * t
        let color = Self.wordColor(w.word, dark: dark)
        return Text(w.word)
            .font(.system(size: size, weight: t > 0.6 ? .bold : (t > 0.3 ? .semibold : .medium), design: .rounded))
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .foregroundStyle(color)
            .shadow(color: dark ? color.opacity(0.7) : .clear, radius: dark ? 6 : 0)
            .accessibilityLabel("\(w.word), \(w.count) times")
    }

    /// Biggest words in the middle, smaller ones toward the edges, so the cloud looks like a cloud.
    private static func cloudOrder(_ words: [TypingStats.Snapshot.Word]) -> [TypingStats.Snapshot.Word] {
        var front: [TypingStats.Snapshot.Word] = []
        var back: [TypingStats.Snapshot.Word] = []
        for (i, w) in words.enumerated() {
            if i % 2 == 0 { back.append(w) } else { front.append(w) }
        }
        return front.reversed() + back
    }

    private static func wordColor(_ word: String, dark: Bool) -> Color {
        let palette: [Color] = dark
            ? [Color(red: 0.45, green: 0.85, blue: 1.0), Color(red: 0.78, green: 0.58, blue: 1.0),
               Color(red: 1.0, green: 0.55, blue: 0.82), Color(red: 0.55, green: 1.0, blue: 0.85),
               Color(red: 1.0, green: 0.78, blue: 0.45), Color(red: 0.62, green: 0.68, blue: 1.0),
               Color(red: 0.95, green: 0.95, blue: 1.0)]
            : [Color(red: 0.20, green: 0.25, blue: 0.75), Color(red: 0.50, green: 0.20, blue: 0.75),
               Color(red: 0.80, green: 0.15, blue: 0.50), Color(red: 0.05, green: 0.50, blue: 0.55),
               Color(red: 0.80, green: 0.40, blue: 0.05), Color(red: 0.10, green: 0.45, blue: 0.85)]
        var hash = 0
        for scalar in word.unicodeScalars { hash = (hash &* 31 &+ Int(scalar.value)) & 0x7fff_ffff }
        return palette[hash % palette.count]
    }

    // MARK: Headline numbers

    private func headline(_ s: TypingStats.Snapshot) -> some View {
        let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
        return VStack(spacing: 12) {
            LazyVGrid(columns: columns, spacing: 12) {
                StatTile(icon: "keyboard", title: "Words typed", value: Self.number(s.totalTyped),
                         detail: "all time", dark: dark)
                StatTile(icon: "sun.max", title: "Today", value: Self.number(s.today.words),
                         detail: "\(Self.number(s.today.typed)) typed, \(Self.number(s.today.dictated)) said", dark: dark)
                StatTile(icon: "speedometer", title: "Average WPM",
                         value: s.averageWPM.map { Self.number(Int($0.rounded())) } ?? "–",
                         detail: "while typing", dark: dark)
                StatTile(icon: "bolt.fill", title: "Best WPM",
                         value: s.bestWPM.map { Self.number(Int($0.rounded())) } ?? "–",
                         detail: "burst of 10+ words", dark: dark)
                StatTile(icon: "flame.fill", title: "Streak", value: "\(s.currentStreak) d",
                         detail: "longest \(s.longestStreak) d", dark: dark)
                StatTile(icon: "wand.and.stars", title: "Autocorrect", value: Self.number(s.totalFixes),
                         detail: "\(Self.number(s.totalUndos)) undone", dark: dark)
            }
            voiceShare(s)
        }
    }

    private func voiceShare(_ s: TypingStats.Snapshot) -> some View {
        let share = s.dictatedShare
        let voicePercent = Int((share * 100).rounded())
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Voice vs typing", systemImage: "waveform")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(verbatim: "\(voicePercent)% said · \(100 - voicePercent)% typed")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            GeometryReader { geo in
                HStack(spacing: 0) {
                    Rectangle()
                        .fill(LinearGradient(colors: [.pink, .purple], startPoint: .leading, endPoint: .trailing))
                        .frame(width: geo.size.width * share)
                    Rectangle()
                        .fill(LinearGradient(colors: [.indigo, .cyan], startPoint: .leading, endPoint: .trailing))
                }
            }
            .frame(height: 10)
            .clipShape(Capsule())
            Text("\(Self.number(s.totalDictated)) words dictated, \(Self.number(s.totalTyped)) typed"
                 + (s.totalSwiped > 0 ? " (\(Self.number(s.totalSwiped)) swiped)" : ""))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .modifier(GlassCard(dark: dark))
    }

    // MARK: Charts

    private var accent: Color { dark ? Color(red: 0.55, green: 0.80, blue: 1.0) : .indigo }
    private var accent2: Color { dark ? Color(red: 0.80, green: 0.55, blue: 1.0) : .purple }

    private func hourCard(_ s: TypingStats.Snapshot) -> some View {
        let peak = s.hours.max() ?? 0
        let peakHour = s.hours.firstIndex(of: peak) ?? 0
        return VStack(alignment: .leading, spacing: 10) {
            chartTitle("By hour of day",
                       subtitle: peak > 0 ? "Busiest around \(Self.hourText(peakHour))" : nil)
            Chart {
                ForEach(0..<24, id: \.self) { h in
                    BarMark(x: .value("Hour", h), y: .value("Words", s.hours.indices.contains(h) ? s.hours[h] : 0))
                        .foregroundStyle(h == peakHour && peak > 0 ? accent2 : accent)
                        .cornerRadius(3)
                }
            }
            .chartXAxis {
                AxisMarks(values: [0, 6, 12, 18]) { value in
                    AxisGridLine()
                    if let h = value.as(Int.self) {
                        AxisValueLabel {
                            Text(Self.hourText(h))
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 3))
            }
            .frame(height: 160)
        }
        .modifier(GlassCard(dark: dark))
    }

    private func weekdayCard(_ s: TypingStats.Snapshot) -> some View {
        let items = Self.weekdayItems(s)
        let peak = items.map(\.count).max() ?? 0
        return VStack(alignment: .leading, spacing: 10) {
            chartTitle("By day of week",
                       subtitle: peak > 0 ? items.first(where: { $0.count == peak }).map { "Most on \($0.fullName)" } : nil)
            Chart {
                ForEach(items) { item in
                    BarMark(x: .value("Day", item.name), y: .value("Words", item.count))
                        .foregroundStyle(item.count == peak && peak > 0 ? accent2 : accent)
                        .cornerRadius(4)
                }
            }
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 3))
            }
            .frame(height: 150)
        }
        .modifier(GlassCard(dark: dark))
    }

    private func monthCard(_ s: TypingStats.Snapshot) -> some View {
        let days = s.lastDays(30)
        let total = days.reduce(0) { $0 + $1.words }
        return VStack(alignment: .leading, spacing: 10) {
            chartTitle("Last 30 days", subtitle: "\(Self.number(total)) words")
            Chart {
                ForEach(days) { d in
                    AreaMark(x: .value("Day", d.date, unit: .day), y: .value("Words", d.words))
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(LinearGradient(colors: [accent2.opacity(0.55), accent.opacity(0.05)],
                                                        startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("Day", d.date, unit: .day), y: .value("Words", d.words))
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(accent)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                }
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .day, count: 7)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                }
            }
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 3))
            }
            .frame(height: 170)
        }
        .modifier(GlassCard(dark: dark))
    }

    private func chartTitle(_ title: String, subtitle: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.title3.weight(.semibold))
            if let subtitle {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Heatmap

    private func heatmapCard(_ s: TypingStats.Snapshot) -> some View {
        let weeks = Self.heatmapWeeks(s)
        let peak = weeks.flatMap { $0.cells }.map(\.words).max() ?? 0
        return VStack(alignment: .leading, spacing: 10) {
            chartTitle("Last 12 weeks", subtitle: "Each column is a week, each square a day")
            HStack(alignment: .top, spacing: 4) {
                ForEach(weeks) { week in
                    VStack(spacing: 4) {
                        ForEach(week.cells) { cell in
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(heatColor(cell, peak: peak))
                                .aspectRatio(1, contentMode: .fit)
                                .accessibilityLabel(cell.spoken)
                                .accessibilityHidden(cell.future)
                        }
                    }
                }
            }
            HStack(spacing: 4) {
                Spacer()
                Text("Less").font(.caption2).foregroundStyle(.secondary)
                ForEach(0..<5, id: \.self) { level in
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(levelColor(level))
                        .frame(width: 11, height: 11)
                }
                Text("More").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .modifier(GlassCard(dark: dark))
    }

    private func heatColor(_ cell: HeatCell, peak: Int) -> Color {
        if cell.future { return .clear }
        guard cell.words > 0, peak > 0 else { return levelColor(0) }
        let level = 1 + Swift.min(3, Int(Double(cell.words) / Double(peak) * 4))
        return levelColor(Swift.min(level, 4))
    }

    private func levelColor(_ level: Int) -> Color {
        switch level {
        case 0: return Color.primary.opacity(0.08)
        case 1: return Color(red: 0.40, green: 0.25, blue: 0.75).opacity(dark ? 0.55 : 0.35)
        case 2: return Color(red: 0.55, green: 0.35, blue: 0.95).opacity(dark ? 0.75 : 0.6)
        case 3: return Color(red: 0.40, green: 0.60, blue: 1.0).opacity(dark ? 0.9 : 0.8)
        default: return dark ? Color(red: 0.55, green: 0.95, blue: 1.0) : Color(red: 0.10, green: 0.45, blue: 0.90)
        }
    }

    private static func heatmapWeeks(_ s: TypingStats.Snapshot) -> [HeatWeek] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let sinceWeekStart = (cal.component(.weekday, from: today) - cal.firstWeekday + 7) % 7
        let weekStart = cal.date(byAdding: .day, value: -sinceWeekStart, to: today) ?? today
        let start = cal.date(byAdding: .day, value: -7 * 11, to: weekStart) ?? weekStart
        var weeks: [HeatWeek] = []
        for w in 0..<12 {
            var cells: [HeatCell] = []
            for d in 0..<7 {
                let date = cal.date(byAdding: .day, value: w * 7 + d, to: start) ?? start
                let future = date > today
                let words = future ? 0 : s.day(on: date).words
                cells.append(HeatCell(id: w * 7 + d, words: words, future: future,
                                      label: date.formatted(date: .abbreviated, time: .omitted)))
            }
            weeks.append(HeatWeek(id: w, cells: cells))
        }
        return weeks
    }

    // MARK: Reset

    private var resetButton: some View {
        Button(role: .destructive) {
            confirmReset = true
        } label: {
            Label("Reset stats", systemImage: "trash")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .tint(.red)
        .padding(.top, 8)
    }

    // MARK: Helpers

    private static func number(_ n: Int) -> String {
        n.formatted(.number)
    }

    private static func hourText(_ hour: Int) -> String {
        let date = Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: Date()) ?? Date()
        return date.formatted(.dateTime.hour())
    }

    private static func weekdayItems(_ s: TypingStats.Snapshot) -> [WeekdayCount] {
        let cal = Calendar.current
        let short = cal.shortWeekdaySymbols
        let full = cal.weekdaySymbols
        var items: [WeekdayCount] = []
        for offset in 0..<7 {
            let index = (cal.firstWeekday - 1 + offset) % 7   // 0 = Sunday
            let count = s.weekdays.indices.contains(index) ? s.weekdays[index] : 0
            let name = short.indices.contains(index) ? short[index] : "\(index + 1)"
            let fullName = full.indices.contains(index) ? full[index] : name
            items.append(WeekdayCount(id: index, name: name, fullName: fullName, count: count))
        }
        return items
    }
}

// MARK: - Pieces

private struct WeekdayCount: Identifiable {
    let id: Int
    let name: String
    let fullName: String
    let count: Int
}

private struct HeatCell: Identifiable {
    let id: Int
    let words: Int
    let future: Bool
    let label: String

    var spoken: String { future ? "" : label + ": " + String(words) + " words" }
}

private struct HeatWeek: Identifiable {
    let id: Int
    let cells: [HeatCell]
}

private struct StatTile: View {
    let icon: String
    let title: String
    let value: String
    let detail: String
    let dark: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .modifier(GlassCard(dark: dark, padding: 12))
        .accessibilityElement(children: .combine)
    }
}

/// Frosted glass card with a faint edge highlight.
struct GlassCard: ViewModifier {
    let dark: Bool
    var padding: CGFloat = 16

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.ultraThinMaterial, in: shape)
            .overlay(
                shape.strokeBorder(
                    LinearGradient(colors: [Color.white.opacity(dark ? 0.35 : 0.8), Color.white.opacity(dark ? 0.05 : 0.2)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(dark ? 0.35 : 0.08), radius: 12, x: 0, y: 6)
    }
}

/// Deep-space gradient with nebula glows; stars in dark mode, a soft pastel nebula in light mode.
struct SpaceBackdrop: View {
    let dark: Bool

    var body: some View {
        ZStack {
            LinearGradient(
                colors: dark
                    ? [Color(red: 0.02, green: 0.02, blue: 0.07), Color(red: 0.07, green: 0.03, blue: 0.16),
                       Color(red: 0.01, green: 0.04, blue: 0.10)]
                    : [Color(red: 0.94, green: 0.93, blue: 1.0), Color(red: 0.99, green: 0.95, blue: 0.99),
                       Color(red: 0.91, green: 0.95, blue: 1.0)],
                startPoint: .top, endPoint: .bottom)
            glow(Color(red: 0.55, green: 0.25, blue: 0.95), size: 460, x: -130, y: -260)
            glow(Color(red: 0.95, green: 0.30, blue: 0.65), size: 380, x: 150, y: 40)
            glow(Color(red: 0.20, green: 0.65, blue: 1.0), size: 420, x: -90, y: 330)
            StarField(color: dark ? .white : Color(red: 0.35, green: 0.30, blue: 0.70), strength: dark ? 1 : 0.35)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func glow(_ color: Color, size: CGFloat, x: CGFloat, y: CGFloat) -> some View {
        Circle()
            .fill(RadialGradient(colors: [color.opacity(dark ? 0.40 : 0.16), color.opacity(0)],
                                 center: .center, startRadius: 0, endRadius: size / 2))
            .frame(width: size, height: size)
            .offset(x: x, y: y)
            .blur(radius: 20)
    }
}

/// Fixed scatter of stars (same every time, no animation).
private struct StarField: View {
    let color: Color
    let strength: Double

    var body: some View {
        Canvas { context, size in
            var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
            func next() -> Double {
                seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return Double(seed >> 11) / 9_007_199_254_740_992.0
            }
            for _ in 0..<160 {
                let x = next() * size.width
                let y = next() * size.height
                let r = 0.4 + next() * 1.3
                let alpha = (0.2 + next() * 0.7) * strength
                let rect = CGRect(x: x, y: y, width: r * 2, height: r * 2)
                context.fill(Path(ellipseIn: rect), with: .color(color.opacity(alpha)))
            }
        }
    }
}

/// Lays words out in centred rows, wrapping to the available width.
private struct CloudLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 4

    private struct Row {
        var items: [(index: Int, size: CGSize)] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = Self.usableWidth(proposal.width)
        let rows = arrange(width: width, subviews: subviews)
        let height = rows.reduce(CGFloat(0)) { $0 + $1.height } + lineSpacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = arrange(width: bounds.width, subviews: subviews)
        var y = bounds.minY
        for row in rows {
            var x = bounds.minX + (bounds.width - row.width) / 2
            for item in row.items {
                subviews[item.index].place(
                    at: CGPoint(x: x, y: y + (row.height - item.size.height) / 2),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(width: item.size.width, height: item.size.height))
                x += item.size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private static func usableWidth(_ proposed: CGFloat?) -> CGFloat {
        if let w = proposed, w.isFinite, w > 0 { return w }
        return 340
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            var size = subviews[index].sizeThatFits(.unspecified)
            size.width = min(size.width, width)
            let needed = current.items.isEmpty ? size.width : current.width + spacing + size.width
            if needed > width, !current.items.isEmpty {
                rows.append(current)
                current = Row()
            }
            current.width = current.items.isEmpty ? size.width : current.width + spacing + size.width
            current.height = max(current.height, size.height)
            current.items.append((index: index, size: size))
        }
        if !current.items.isEmpty { rows.append(current) }
        return rows
    }
}
