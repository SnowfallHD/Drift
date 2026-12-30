import RemoteCore
import SwiftUI

struct SystemActivityView: View {
    let model: ViewerModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSize
    @State private var selected = MacMetric.cpu

    private var compact: Bool { verticalSize == .compact && !typeSize.isAccessibilitySize }
    private var session: Bool { model.phase == .live }
    private var practice: Bool { model.phase == .practice }
    private var readings: [SystemReading] {
        if practice { return Self.demo }
        if session { return model.readings }
        return model.lastReading.map { [$0] } ?? []
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("System activity").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 5)
                Button("Done") { dismiss() }
                    .font(.body.weight(.medium))
                    .padding(.horizontal, 16).frame(minHeight: 38)
                    .background(.thinMaterial, in: .capsule)
            }
            .padding(.horizontal, 18).padding(.vertical, compact ? 5 : 12)
            Group {
                if phase != .active {
                    Color.night.ignoresSafeArea()
                } else if let last = readings.last {
                    GeometryReader { geo in
                        let wide = geo.size.width >= 650 && geo.size.width > geo.size.height
                        let tall = geo.size.width >= 550 && geo.size.height > geo.size.width
                        ScrollView {
                            VStack(alignment: .leading, spacing: compact ? 10 : 20) {
                                if wide && !typeSize.isAccessibilitySize {
                                    header(last)
                                    HStack(alignment: .top, spacing: 18) {
                                        cards(last.sample)
                                        detail(last.sample)
                                    }
                                } else {
                                    // On a tall inner display, keep the readings above the
                                    // hinge and give the selected trend the lower panel.
                                    VStack(alignment: .leading, spacing: tall ? 10 : 20) {
                                        header(last)
                                        cards(last.sample, tall: tall)
                                    }
                                    .frame(minHeight: tall ? (geo.division?.maxY ?? geo.size.height / 2) : nil,
                                           alignment: .top)
                                    detail(last.sample, expanded: tall)
                                }
                            }
                            .frame(maxWidth: 960).padding(compact ? 12 : 18).frame(maxWidth: .infinity)
                        }.scrollBounceBehavior(.basedOnSize)
                    }
                } else {
                    ContentUnavailableView("No readings yet", systemImage: "waveform.path.ecg",
                                           description: Text(emptyMessage))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .privacySensitive()
        }
        .background(DriftBackground())
    }

    private var emptyMessage: String {
        if model.sharing { return "System readings require a connection through Drift Host." }
        if session { return "Readings usually arrive within a few seconds. If they don’t, update Drift Host and turn on Show system activity before starting sharing." }
        return "Turn on “Show system activity” in Drift Host before sharing. Connect to this Mac to update the reading here and in widgets."
    }

    private func header(_ last: SystemReading) -> some View {
        let layout = compact ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
        return layout {
            HStack {
                Text(session || practice ? model.name : (model.selectedMac?.name ?? "Mac"))
                    .font(.system(compact ? .headline : .title, design: .rounded, weight: .bold)).lineLimit(2)
                Spacer()
                if practice {
                    Text("Simulated").foregroundStyle(Color.amber).font(.caption.bold())
                        .padding(.horizontal, 10).padding(.vertical, 6).background(Color.amber.opacity(0.11), in: .capsule)
                } else if session {
                    TimelineView(.periodic(from: .now, by: 2)) { time in
                        let fresh = abs(time.date.timeIntervalSince(last.date)) < 6
                        HStack(spacing: 6) {
                            Circle().fill(fresh ? Color.signal : .amber).frame(width: 7, height: 7)
                            Text(fresh ? "Live" : "Delayed")
                        }.font(.caption.bold())
                    }
                }
            }
            if practice {
                Text("Sample readings · 1 minute").font(.subheadline).foregroundStyle(.muted)
            } else {
                Text("Last reading \(last.date.formatted(date: .abbreviated, time: session ? .standard : .shortened))")
                    .monospacedDigit().font(.subheadline).foregroundStyle(.muted)
            }
        }
    }

    private func cards(_ sample: SystemSample, tall: Bool = false) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: typeSize.isAccessibilitySize ? 1 : 2)
        return LazyVGrid(columns: columns, spacing: 12) {
            ForEach(MacMetric.allCases) { metric in
                let active = selected == metric
                Button {
                    selected = metric
                } label: {
                    VStack(alignment: .leading, spacing: compact ? 5 : 8) {
                        HStack(spacing: 7) {
                            Image(systemName: metric.symbol).foregroundStyle(metric.color)
                            Text(metric.title).foregroundStyle(.white.opacity(0.83)).lineLimit(1).minimumScaleFactor(0.76)
                        }.font(.subheadline.weight(.medium))
                        Text(metric.formatted(sample)).font(.system(compact ? .title3 : .title, design: .rounded, weight: .semibold))
                            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                        if readings.count > 1 && metric.value(sample) != nil {
                            MiniGraph(values: readings.map { metric.value($0.sample) }, tint: metric.color)
                                .frame(height: compact ? 29 : 44).accessibilityHidden(true)
                        } else {
                            Text(summary(metric, sample))
                                .font(.caption).foregroundStyle(.muted).lineLimit(2).frame(minHeight: 32, alignment: .top)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, compact ? 10 : 15)
                    .padding(.vertical, compact || tall ? 10 : 15)
                    .background(.deck, in: .rect(cornerRadius: 22))
                    .overlay {
                        RoundedRectangle(cornerRadius: 22)
                            .strokeBorder(active ? metric.color.opacity(0.82) : .line, lineWidth: active ? 1.5 : 1)
                    }
                    .contentShape(.rect(cornerRadius: 22))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
    }

    private func detail(_ sample: SystemSample, expanded: Bool = false) -> some View {
        let values = readings.compactMap { selected.value($0.sample) }
        return VStack(alignment: .leading, spacing: compact ? 10 : 14) {
            Label(selected.title, systemImage: selected.symbol)
                .font(.headline).foregroundStyle(selected.color)
            if values.count > 1 {
                MiniGraph(values: readings.map { selected.value($0.sample) }, tint: selected.color, grid: true)
                    .frame(height: expanded ? 182 : (compact ? 75 : 115)).accessibilityHidden(true)
                HStack {
                    Text("Low \(display(values.min()))")
                    Spacer()
                    Text("Avg \(display(values.reduce(0, +) / Double(values.count)))")
                    Spacer()
                    Text("High \(display(values.max()))")
                }.font(.caption.weight(.medium)).foregroundStyle(.muted).monospacedDigit()
            }
            Text(explanation(sample))
                .font(.subheadline).lineSpacing(2).foregroundStyle(.white.opacity(0.86))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(compact ? 13 : 18).instrumentPanel()
    }

    private func display(_ value: Double?) -> String {
        value.map { selected.formatted(value: $0) } ?? "—"
    }

    private func summary(_ metric: MacMetric, _ sample: SystemSample) -> String {
        switch metric {
        case .cpu: return sample.cpuPercent == nil ? "Unavailable" : "Across all cores"
        case .memory:
            guard let used = sample.memoryUsed else { return "Unavailable" }
            let gb = Double(used) / 1_073_741_824
            return "\(gb.formatted(.number.precision(.fractionLength(1)))) of \(sample.memoryTotal / 1_073_741_824) GB"
        case .temperature: return "Thermal state · \(sample.thermalLabel)"
        case .power: return sample.powerLabel ?? (sample.watts == nil ? "Unavailable" : "System load")
        }
    }

    private func explanation(_ sample: SystemSample) -> String {
        switch selected {
        case .cpu:
            return sample.cpuPercent == nil ? "CPU load is unavailable for this interval." :
                "The share of time all CPU cores spent working since the previous sample."
        case .memory:
            guard sample.memoryUsed != nil else { return "Memory use is unavailable on this Mac." }
            return "\(summary(.memory, sample)) in use. This estimate includes app, wired and compressed memory."
        case .temperature:
            let source = sample.batteryCelsius == nil ? "No battery temperature sensor is available." :
                "The temperature comes from the Mac’s battery pack."
            return "\(source) macOS reports the system’s thermal state as \(sample.thermalLabel.lowercased())."
        case .power:
            let source = sample.watts == nil ? "This Mac doesn’t report system wattage." : "Total system power drawn by the Mac."
            return [sample.powerLabel, source].compactMap { $0 }.joined(separator: "\n")
        }
    }

    // Offline only. These samples never enter the saved widget readings or the connection.
    private static let demo: [SystemReading] = {
        let variation = [2, 4, 1, 3, 8, 18, 5, 2, 3, 0, 2, 5, 2, 3, 2, 8, 32, 21, 7, 3, 5, 4, 1, 2, 0, 5, 7, 8, 3, 4]
        return variation.enumerated().map { index, val in
            let n = Double(index)
            let used = UInt64((8.3 + n * 0.03 + 0.23 * sin(n / 2.5)) * 1_073_741_824)
            let sample = SystemSample(cpuPercent: 18 + Double(val), memoryUsed: used, memoryTotal: 16 * 1_073_741_824,
                                      thermal: .nominal, batteryCelsius: 33.5 + (n / 20).rounded() * 0.4 + n * 0.02,
                                      watts: 10.2 + Double(val) * 0.41 + 1.6 * cos(n / 2),
                                      batteryPercent: 82, externalPower: false)
            return SystemReading(date: .now.addingTimeInterval(-2 * (29 - n)), sample: sample)
        }
    }()
}

private struct MiniGraph: View {
    let values: [Double?]
    let tint: Color
    var grid = false

    var body: some View {
        Canvas { ctx, size in
            let valid = values.compactMap { $0 }
            guard values.count > 1, let low = valid.min(), let high = valid.max() else { return }
            let spread = max(high - low, 1)
            let floor = (low + high - spread) / 2
            let step = (size.width - 8) / CGFloat(values.count - 1)
            if grid {
                for i in 0...3 {
                    let y = 5 + (size.height - 10) * CGFloat(i) / 3
                    var line = Path()
                    line.move(to: CGPoint(x: 0, y: y))
                    line.addLine(to: CGPoint(x: size.width, y: y))
                    ctx.stroke(line, with: .color(.line), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                }
            }
            var path = Path()
            var origin: CGPoint?
            for (i, value) in values.enumerated() {
                guard let value else { continue }
                let point = CGPoint(x: 4 + step * Double(i), y: 5 + (size.height - 10) * (1 - (value - floor) / spread))
                if origin == nil { origin = point; path.move(to: point) }
                else { path.addLine(to: point) }
                if i == values.count - 1 || values[i + 1] == nil {
                    var area = path
                    area.addLine(to: CGPoint(x: point.x, y: size.height))
                    area.addLine(to: CGPoint(x: origin?.x ?? point.x, y: size.height))
                    area.closeSubpath()
                    ctx.fill(area, with: .linearGradient(Gradient(colors: [tint.opacity(0.28), tint.opacity(0.01)]),
                                                         startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                    ctx.stroke(path, with: .color(tint), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    ctx.fill(Path(ellipseIn: CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6)), with: .color(tint))
                    path = Path()
                    origin = nil
                }
            }
        }
    }
}
