import SwiftUI

/// Your keyboard as pictures: a thermal heat map of how often you press each key, and a calibration map of
/// where your finger really lands on each letter, with the numbers behind them (most-missed key, drift,
/// furthest-off key). Read from the file the keyboard keeps in the App Group; everything stays on this iPhone.
struct KeyboardMapsScreen: View {
    enum Mode: String, CaseIterable, Identifiable {
        case heat, calibration
        var id: String { rawValue }
        var title: String { self == .heat ? "Heat map" : "Calibration" }
    }

    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var map: TouchCalibration.Map?
    @State private var mode: Mode = .heat
    @State private var showCounts = false
    @State private var exaggerate = true
    @State private var tuneAll = Prefs.tuneAllKeys
    @State private var confirmHeatReset = false
    @State private var confirmCalibrationReset = false

    private var dark: Bool { scheme == .dark }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                InfoLabel("Map", "Heat map shows how often you press each key. Calibration shows where your finger really lands on each letter. This only changes which picture this screen shows.")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Picker("Map", selection: $mode) {
                    ForEach(Mode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)

                if let map {
                    if mode == .heat { heatCard(map) } else { calibrationCard(map) }
                    numbersCard(map)
                    if mode == .heat { hottestCard(map) } else { missesCard(map) }
                }

                privacyNote
                resetButtons
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background { SpaceBackdrop(dark: dark).ignoresSafeArea() }
        .navigationTitle("Keyboard Maps")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { reload() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { reload() }
        }
        .confirmationDialog("Clear the heat map?", isPresented: $confirmHeatReset, titleVisibility: .visible) {
            Button("Clear heat map", role: .destructive) {
                TouchCalibration.shared.resetHeatMap()
                reload()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Key press counts start over. Touch calibration is kept.")
        }
        .confirmationDialog("Start touch calibration over?", isPresented: $confirmCalibrationReset,
                            titleVisibility: .visible) {
            Button("Reset calibration", role: .destructive) {
                TouchCalibration.shared.reset()
                reload()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The keyboard forgets where your fingers land and which keys you miss, then learns it again as you type. The heat map is kept.")
        }
    }

    private func reload() {
        TouchCalibration.shared.reload()
        map = TouchCalibration.shared.map()
    }

    // MARK: Heat map

    private func heatCard(_ map: TouchCalibration.Map) -> some View {
        let total = map.taps.values.reduce(0, +)
        return VStack(alignment: .leading, spacing: 10) {
            Label("How much you press each key", systemImage: "flame.fill")
                .font(.headline)
            if total == 0 {
                Text("Type with the Hushkeys keyboard and this fills in, hottest where you press most.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            KeyboardCanvas(aspect: KeyMapLayout.aspect) { context, size in
                ThermalMap.draw(in: &context, size: size, taps: map.taps, showCounts: showCounts)
            }
            ThermalLegend()
            Toggle(isOn: $showCounts) {
                InfoLabel("Show counts on keys", "When on, each key in the picture shows how many times you've pressed it instead of its letter. Only changes this picture. Off each time you open this screen.")
            }
                .font(.subheadline)
        }
        .modifier(GlassCard(dark: dark))
    }

    private func hottestCard(_ map: TouchCalibration.Map) -> some View {
        let total = map.taps.values.reduce(0, +)
        let top = map.taps.sorted { $0.value > $1.value }.prefix(8)
        return VStack(alignment: .leading, spacing: 8) {
            Label("Hottest keys", systemImage: "chart.bar.fill")
                .font(.headline)
            if top.isEmpty {
                Text("Nothing yet.").font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(Array(top), id: \.key) { item in
                let ratio = Double(item.value) / Double(max(top.first?.value ?? 1, 1))
                HStack(spacing: 10) {
                    Text(KeyMapLayout.name(item.key))
                        .font(.subheadline.monospaced().weight(.semibold))
                        .frame(width: 64, alignment: .leading)
                    GeometryReader { geo in
                        Capsule()
                            .fill(ThermalMap.gradientColor(0.35 + 0.65 * ratio))
                            .frame(width: max(6, geo.size.width * ratio))
                    }
                    .frame(height: 10)
                    Text(total == 0 ? "" : KeyboardMapsScreen.percent(Double(item.value) / Double(total)))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                }
            }
        }
        .modifier(GlassCard(dark: dark))
    }

    // MARK: Calibration map

    private func calibrationCard(_ map: TouchCalibration.Map) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Where your finger lands", systemImage: "scope")
                .font(.headline)
            Text(map.overall.samples == 0
                 ? "Type real words with the keyboard and your touches show up here as dots around each key."
                 : "Each dot is one of your recent taps. The arrow points from the middle of the key to where you hit on average. Redder keys get missed more. Numbers, space, return, delete, shift and 123 learn too, from every press you don't take back.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            KeyboardCanvas(aspect: KeyMapLayout.aspect) { context, size in
                CalibrationMap.draw(in: &context, size: size, map: map, exaggerate: exaggerate ? 3 : 1)
            }
            let offMap = KeyMapStats.offMapKeys(map)
            if !offMap.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Symbol and other keys")
                        .font(.subheadline.weight(.semibold))
                    ForEach(offMap, id: \.key) { item in
                        HStack {
                            Text(KeyMapLayout.name(item.key))
                                .font(.subheadline.monospaced().weight(.bold))
                                .frame(minWidth: 34, alignment: .leading)
                            Text(KeyMapStats.describe(dx: item.offset.dx, dy: item.offset.dy))
                                .font(.subheadline)
                            Spacer()
                            Text("\(item.offset.samples.formatted()) taps")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Toggle(isOn: $tuneAll) {
                InfoLabel("Tune every key, not just letters", "When on, the number row, space, return, delete, shift and the 123 and symbol keys also learn where you really hit them, and their borders follow a little. Off, only letters are tuned. On by default.")
            }
                .font(.subheadline)
                .onChange(of: tuneAll) { _, on in Prefs.tuneAllKeys = on }
            Toggle(isOn: $exaggerate) {
                InfoLabel("Make arrows 3 times longer", "Each arrow runs from a key's middle to where you hit it on average. When on, the arrows are drawn 3 times longer so small drifts are easy to see. Only changes this picture. On each time you open this screen.")
            }
                .font(.subheadline)
        }
        .modifier(GlassCard(dark: dark))
    }

    private func missesCard(_ map: TouchCalibration.Map) -> some View {
        let ranked = map.misses.sorted { $0.value > $1.value }.prefix(6)
        return VStack(alignment: .leading, spacing: 8) {
            Label("Most missed keys", systemImage: "target")
                .font(.headline)
            if ranked.isEmpty {
                Text("No misses recorded yet. A miss counts when autocorrect fixes a slipped letter and you keep the fix.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(ranked), id: \.key) { item in
                let instead = map.missedTo[item.key]?.max { $0.value < $1.value }
                HStack {
                    Text(item.key.uppercased())
                        .font(.title3.monospaced().weight(.bold))
                        .frame(width: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Missed \(item.value.formatted()) \(item.value == 1 ? "time" : "times"), \(Self.percent(KeyMapStats.missRate(map, item.key))) of the time")
                            .font(.subheadline)
                        if let instead {
                            Text("Usually hit \(instead.key.uppercased()) instead")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                }
            }
        }
        .modifier(GlassCard(dark: dark))
    }

    // MARK: Numbers

    private func numbersCard(_ map: TouchCalibration.Map) -> some View {
        let presses = map.taps.values.reduce(0, +)
        let mostMissed = map.misses.max { $0.value < $1.value }
        let furthest = KeyMapStats.furthestOff(map)
        let hottest = map.taps.max { $0.value < $1.value }
        return VStack(alignment: .leading, spacing: 12) {
            Label("Your numbers", systemImage: "number")
                .font(.headline)
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .topLeading), GridItem(.flexible(), alignment: .topLeading)],
                      spacing: 14) {
                stat("Most missed key", mostMissed.map { $0.key.uppercased() } ?? "None yet",
                     mostMissed.map { "\($0.value.formatted()) misses" })
                stat("Where you drift", KeyMapStats.drift(map.overall),
                     map.overall.samples == 0 ? nil : "across all letters")
                stat("Furthest-off key", furthest.map { $0.key.uppercased() } ?? "None yet",
                     furthest.map { KeyMapStats.describe(dx: $0.offset.dx, dy: $0.offset.dy) })
                stat("Most pressed", hottest.map { KeyMapLayout.name($0.key) } ?? "None yet",
                     hottest.map { "\($0.value.formatted()) presses" })
                stat("Key presses mapped", presses.formatted(), nil)
                stat("Taps calibrated", KeyMapStats.calibratedTaps(map).formatted(),
                     map.overall.samples < 30 ? "still learning" : "tuning your keys")
            }
        }
        .modifier(GlassCard(dark: dark))
    }

    private func stat(_ title: String, _ value: String, _ detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.7)
            if let detail { Text(detail).font(.caption2).foregroundStyle(.secondary) }
        }
    }

    private var privacyNote: some View {
        Label("Stored only on this iPhone. Password, email and link fields are never counted.", systemImage: "lock.fill")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var resetButtons: some View {
        HStack {
            Button("Clear heat map", role: .destructive) { confirmHeatReset = true }
            Spacer()
            Button("Reset calibration", role: .destructive) { confirmCalibrationReset = true }
        }
        .font(.footnote)
        .padding(.horizontal, 4)
        .padding(.bottom, 8)
    }

    static func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }
}

// MARK: - Shared pieces

/// A Canvas with the keyboard's shape.
private struct KeyboardCanvas: View {
    let aspect: CGFloat
    let draw: (inout GraphicsContext, CGSize) -> Void

    var body: some View {
        Canvas { context, size in draw(&context, size) }
            .aspectRatio(aspect, contentMode: .fit)
            .background(Color.black, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// The keyboard as the maps draw it: x in letter-key widths, y in rows, like the keyboard's own key units.
enum KeyMapLayout {
    struct Key {
        let id: String
        let label: String
        /// In key units: x and width in letter-key widths, y and height in rows.
        let rect: CGRect
        let isLetter: Bool
    }

    static let columns: CGFloat = 10
    static let rows: CGFloat = 5
    /// A row is about 1.27 key widths tall on the keyboard.
    static let rowRatio: CGFloat = 1.27
    static var aspect: CGFloat { columns / (rows * rowRatio) }

    static let keys: [Key] = {
        var keys: [Key] = []
        func row(_ letters: String, y: CGFloat, x: CGFloat, letter: Bool) {
            for (i, c) in letters.enumerated() {
                keys.append(Key(id: String(c), label: letter ? String(c).uppercased() : String(c),
                                rect: CGRect(x: x + CGFloat(i), y: y, width: 1, height: 1), isLetter: letter))
            }
        }
        row("1234567890", y: 0, x: 0, letter: false)
        row("qwertyuiop", y: 1, x: 0, letter: true)
        row("asdfghjkl", y: 2, x: 0.5, letter: true)
        keys.append(Key(id: "shift", label: "⇧", rect: CGRect(x: 0, y: 3, width: 1.35, height: 1), isLetter: false))
        row("zxcvbnm", y: 3, x: 1.5, letter: true)
        keys.append(Key(id: "delete", label: "⌫", rect: CGRect(x: 8.65, y: 3, width: 1.35, height: 1), isLetter: false))
        keys.append(Key(id: "123", label: "123", rect: CGRect(x: 0, y: 4, width: 1.3, height: 1), isLetter: false))
        keys.append(Key(id: ",", label: ",", rect: CGRect(x: 1.3, y: 4, width: 1, height: 1), isLetter: false))
        keys.append(Key(id: "space", label: "space", rect: CGRect(x: 2.3, y: 4, width: 4.7, height: 1), isLetter: false))
        keys.append(Key(id: ".", label: ".", rect: CGRect(x: 7, y: 4, width: 1, height: 1), isLetter: false))
        keys.append(Key(id: "return", label: "return", rect: CGRect(x: 8, y: 4, width: 2, height: 1), isLetter: false))
        return keys
    }()

    static func name(_ id: String) -> String {
        switch id {
        case "space": return "Space"
        case "delete": return "Delete"
        case "return": return "Return"
        case "shift": return "Shift"
        default: return id.count == 1 && id.first?.isLetter == true ? id.uppercased() : id
        }
    }

    /// Points per key unit for a canvas of `size`.
    static func scale(_ size: CGSize) -> (x: CGFloat, y: CGFloat) {
        (size.width / columns, size.height / rows)
    }

    static func frame(_ key: Key, _ size: CGSize) -> CGRect {
        let s = scale(size)
        return CGRect(x: key.rect.minX * s.x, y: key.rect.minY * s.y, width: key.rect.width * s.x, height: key.rect.height * s.y)
    }
}

/// The thermal camera palette ("ironbow"): black, deep purple, magenta, red, orange, yellow, white.
enum ThermalMap {
    private static let stops: [(Double, Double, Double)] = [
        (0.00, 0.00, 0.02), (0.18, 0.04, 0.38), (0.48, 0.07, 0.52), (0.80, 0.16, 0.36),
        (0.96, 0.42, 0.12), (1.00, 0.78, 0.16), (1.00, 1.00, 0.86),
    ]

    static func rgb(_ t: Double) -> (Double, Double, Double) {
        let t = min(max(t, 0), 1) * Double(stops.count - 1)
        let i = min(Int(t), stops.count - 2)
        let f = t - Double(i)
        let a = stops[i], b = stops[i + 1]
        return (a.0 + (b.0 - a.0) * f, a.1 + (b.1 - a.1) * f, a.2 + (b.2 - a.2) * f)
    }

    static func gradientColor(_ t: Double) -> Color {
        let c = rgb(t)
        return Color(red: c.0, green: c.1, blue: c.2)
    }

    /// Heat spreads from each key like warmth on a thermal image: even across the key, fading past its edges.
    static func draw(in context: inout GraphicsContext, size: CGSize, taps: [String: Int], showCounts: Bool) {
        let s = KeyMapLayout.scale(size)
        let keys = KeyMapLayout.keys.compactMap { key -> (CGRect, Double)? in
            guard let count = taps[key.id], count > 0 else { return nil }
            // Wide keys spread the same presses over more area.
            return (key.rect, Double(count) / Double(key.rect.width))
        }
        let cell: CGFloat = 3
        let cols = Int(size.width / cell) + 1, rows = Int(size.height / cell) + 1
        var field = [Double](repeating: 0, count: cols * rows)
        var peak = 0.0
        let sigma = 0.32
        for r in 0..<rows {
            let uy = (CGFloat(r) + 0.5) * cell / s.y
            for c in 0..<cols {
                let ux = (CGFloat(c) + 0.5) * cell / s.x
                var value = 0.0
                for (rect, weight) in keys {
                    let dx = Double(max(rect.minX - ux, 0, ux - rect.maxX))
                    let dy = Double(max(rect.minY - uy, 0, uy - rect.maxY))
                    let d2 = dx * dx + dy * dy
                    if d2 < 1.5 { value += weight * exp(-d2 / (2 * sigma * sigma)) }
                }
                field[r * cols + c] = value
                peak = max(peak, value)
            }
        }
        context.drawLayer { layer in
            layer.addFilter(.blur(radius: 3))
            for r in 0..<rows {
                for c in 0..<cols {
                    let v = peak > 0 ? pow(field[r * cols + c] / peak, 0.55) : 0
                    let rect = CGRect(x: CGFloat(c) * cell, y: CGFloat(r) * cell, width: cell + 0.6, height: cell + 0.6)
                    layer.fill(Path(rect), with: .color(gradientColor(v)))
                }
            }
        }
        // Key outlines and letters, like a thermal camera's overlay.
        for key in KeyMapLayout.keys {
            let frame = KeyMapLayout.frame(key, size).insetBy(dx: 2, dy: 2.5)
            context.stroke(Path(roundedRect: frame, cornerRadius: 5), with: .color(.white.opacity(0.22)), lineWidth: 0.8)
            let count = taps[key.id] ?? 0
            let text = showCounts && count > 0 ? count.formatted() : key.label
            let font: Font = showCounts && count > 0 ? .system(size: 9, weight: .bold).monospacedDigit()
                : .system(size: key.label.count > 2 ? 10 : 14, weight: .semibold)
            context.drawLayer { inner in
                inner.addFilter(.shadow(color: .black.opacity(0.8), radius: 2))
                let label = inner.resolve(Text(text).font(font).foregroundStyle(.white.opacity(0.92)))
                inner.draw(label, at: CGPoint(x: frame.midX, y: frame.midY))
            }
        }
    }
}

/// Cold to hot, under the heat map.
private struct ThermalLegend: View {
    var body: some View {
        VStack(spacing: 4) {
            LinearGradient(colors: (0...6).map { ThermalMap.gradientColor(Double($0) / 6) },
                           startPoint: .leading, endPoint: .trailing)
                .frame(height: 8)
                .clipShape(Capsule())
            HStack {
                Text("Rarely pressed")
                Spacer()
                Text("Pressed most")
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
    }
}

/// Each letter key with your recent taps as dots and an arrow to where you hit on average.
enum CalibrationMap {
    static func draw(in context: inout GraphicsContext, size: CGSize, map: TouchCalibration.Map, exaggerate: CGFloat) {
        let s = KeyMapLayout.scale(size)
        context.fill(Path(CGRect(origin: .zero, size: size)),
                     with: .linearGradient(Gradient(colors: [Color(red: 0.04, green: 0.03, blue: 0.10),
                                                             Color(red: 0.08, green: 0.04, blue: 0.18)]),
                                           startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
        for key in KeyMapLayout.keys {
            let frame = KeyMapLayout.frame(key, size).insetBy(dx: 2, dy: 2.5)
            let shape = Path(roundedRect: frame, cornerRadius: 5)
            if key.isLetter {
                let rate = KeyMapStats.missRate(map, key.id)
                context.fill(shape, with: .color(Color(red: 0.95, green: 0.2, blue: 0.25).opacity(min(0.75, rate * 4))))
                context.fill(shape, with: .color(.white.opacity(0.05)))
            }
            let learned = key.isLetter || map.spots[key.id]?.isEmpty == false
            if learned && !key.isLetter { context.fill(shape, with: .color(.white.opacity(0.05))) }
            context.stroke(shape, with: .color(.white.opacity(learned ? 0.28 : 0.1)), lineWidth: 0.8)
            let label = context.resolve(Text(key.label)
                .font(.system(size: key.label.count > 2 ? 9 : 12, weight: .semibold))
                .foregroundStyle(.white.opacity(learned ? 0.45 : 0.2)))
            context.draw(label, at: CGPoint(x: frame.minX + 7, y: frame.minY + 8))
        }
        for key in KeyMapLayout.keys where key.isLetter || map.spots[key.id]?.isEmpty == false {
            let frame = KeyMapLayout.frame(key, size)
            let center = CGPoint(x: frame.midX, y: frame.midY)
            // Crosshair at the key's middle.
            var cross = Path()
            cross.move(to: CGPoint(x: center.x - 3, y: center.y)); cross.addLine(to: CGPoint(x: center.x + 3, y: center.y))
            cross.move(to: CGPoint(x: center.x, y: center.y - 3)); cross.addLine(to: CGPoint(x: center.x, y: center.y + 3))
            context.stroke(cross, with: .color(.white.opacity(0.35)), lineWidth: 0.7)
            // Your taps.
            for spot in map.spots[key.id] ?? [] {
                let point = CGPoint(x: center.x + CGFloat(spot.x) * s.x, y: center.y + CGFloat(spot.y) * s.y)
                let distance = min(1, hypot(spot.x, spot.y) / 0.5)
                context.fill(Path(ellipseIn: CGRect(x: point.x - 1.6, y: point.y - 1.6, width: 3.2, height: 3.2)),
                             with: .color(ThermalMap.gradientColor(0.45 + 0.55 * distance).opacity(0.7)))
            }
            // Average offset.
            guard let offset = map.keys[key.id], offset.samples > 0 else { continue }
            let end = CGPoint(x: center.x + CGFloat(offset.dx) * s.x * exaggerate,
                              y: center.y + CGFloat(offset.dy) * s.y * exaggerate)
            var arrow = Path()
            arrow.move(to: center)
            arrow.addLine(to: end)
            context.stroke(arrow, with: .color(Color(red: 0.4, green: 0.95, blue: 1)), lineWidth: 1.6)
            context.fill(Path(ellipseIn: CGRect(x: end.x - 2.6, y: end.y - 2.6, width: 5.2, height: 5.2)),
                         with: .color(Color(red: 0.4, green: 0.95, blue: 1)))
        }
    }
}

/// The numbers under the maps.
enum KeyMapStats {
    /// Share of tries at this letter that were misses.
    static func missRate(_ map: TouchCalibration.Map, _ letter: String) -> Double {
        let misses = Double(map.misses[letter] ?? 0)
        let hits = Double(map.keys[letter]?.samples ?? 0)
        return misses + hits == 0 ? 0 : misses / (misses + hits)
    }

    /// The letter whose average touch is furthest from its middle, among letters with enough taps to trust.
    static func furthestOff(_ map: TouchCalibration.Map) -> (key: String, offset: TouchCalibration.Offset)? {
        map.keys.filter { $0.value.samples >= 12 && isLetter($0.key) }
            .max { hypot($0.value.dx, $0.value.dy) < hypot($1.value.dx, $1.value.dy) }
            .map { ($0.key, $0.value) }
    }

    static func isLetter(_ id: String) -> Bool { id.count == 1 && id.first?.isLetter == true }

    /// Letter taps plus presses on every other key that taught calibration.
    static func calibratedTaps(_ map: TouchCalibration.Map) -> Int {
        map.overall.samples + map.keys.filter { !isLetter($0.key) }.reduce(0) { $0 + $1.value.samples }
    }

    /// Keys with calibration that the map above doesn't draw (symbols, #+=, abc), most used first.
    static func offMapKeys(_ map: TouchCalibration.Map) -> [(key: String, offset: TouchCalibration.Offset)] {
        let drawn = Set(KeyMapLayout.keys.map(\.id))
        return map.keys.filter { !drawn.contains($0.key) && !isLetter($0.key) && $0.value.samples > 0 }
            .sorted { $0.value.samples > $1.value.samples }
            .prefix(12)
            .map { ($0.key, $0.value) }
    }

    static func drift(_ overall: TouchCalibration.Offset) -> String {
        overall.samples == 0 ? "Not enough taps" : describe(dx: overall.dx, dy: overall.dy)
    }

    /// "12% low, 4% right", in shares of a key.
    static func describe(dx: Double, dy: Double) -> String {
        var parts: [String] = []
        if abs(dy) >= 0.02 { parts.append("\(KeyboardMapsScreen.percent(abs(dy))) \(dy > 0 ? "low" : "high")") }
        if abs(dx) >= 0.02 { parts.append("\(KeyboardMapsScreen.percent(abs(dx))) \(dx > 0 ? "right" : "left")") }
        return parts.isEmpty ? "Dead center" : parts.joined(separator: ", ")
    }
}
