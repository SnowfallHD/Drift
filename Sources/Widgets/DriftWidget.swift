import AppIntents
import RemoteCore
import SwiftUI
import WidgetKit

struct MacChoice: AppEntity {
    let id: UUID
    let name: String
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Saved Mac"
    static let defaultQuery = MacChoices()
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct MacChoices: EntityQuery {
    func entities(for identifiers: [UUID]) async throws -> [MacChoice] {
        let macs = WidgetStore.read()
        // Preserve the pin even while the phone is locked or if the profile is forgotten.
        return identifiers.map { id in
            MacChoice(id: id, name: macs.first { $0.id == id }?.name ?? "Unavailable Mac")
        }
    }

    func suggestedEntities() async throws -> [MacChoice] {
        WidgetStore.read().map { MacChoice(id: $0.id, name: $0.name) }
    }
}

extension MacMetric: AppEnum {
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Reading" }
    static var caseDisplayRepresentations: [MacMetric: DisplayRepresentation] {
        [.cpu: "CPU", .memory: "Memory", .temperature: "Battery temperature", .power: "Power"]
    }
}

struct WidgetOptions: WidgetConfigurationIntent {
    static var title: LocalizedStringResource { "Mac activity" }
    @Parameter(title: "Pinned Mac") var mac: MacChoice?
    @Parameter(title: "Featured reading", default: .cpu) var metric: MacMetric
}

struct MacEntry: TimelineEntry {
    let date: Date
    let mac: WidgetMac?
    let metric: MacMetric

    static func preview(metric: MacMetric) -> Self {
        let sample = SystemSample(cpuPercent: 28, memoryUsed: 9, memoryTotal: 16, thermal: .nominal,
                                  batteryCelsius: 32.3, watts: 14.2, batteryPercent: 82, externalPower: false)
        let mac = WidgetMac(id: UUID(), name: "My Mac", last: SystemReading(date: .now, sample: sample))
        return Self(date: .now, mac: mac, metric: metric)
    }
}

struct MacProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> MacEntry { .preview(metric: .cpu) }

    func snapshot(for configuration: WidgetOptions, in context: Context) async -> MacEntry {
        context.isPreview ? .preview(metric: configuration.metric) : entry(configuration)
    }

    func timeline(for configuration: WidgetOptions, in context: Context) async -> Timeline<MacEntry> {
        Timeline(entries: [entry(configuration)], policy: .never)
    }

    private func entry(_ configuration: WidgetOptions) -> MacEntry {
        MacEntry(date: .now, mac: WidgetMac.select(id: configuration.mac?.id, in: WidgetStore.read()),
                 metric: configuration.metric)
    }
}

@main
struct DriftWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: WidgetStore.kind, intent: WidgetOptions.self, provider: MacProvider()) { entry in
            MacWidgetView(entry: entry)
                .containerBackground(for: .widget) {
                    LinearGradient(colors: [Color(red: 0.065, green: 0.16, blue: 0.20), .night],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                }
        }
        .configurationDisplayName("Mac activity")
        .description("Reconnect to a saved Mac and see its last shared readings.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular])
    }
}

struct MacWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.showsWidgetContainerBackground) private var background
    let entry: MacEntry

    var body: some View {
        Group {
            if family == .accessoryCircular {
                ZStack {
                    AccessoryWidgetBackground()
                    Image(systemName: "laptopcomputer").font(.title2)
                }
                .accessibilityLabel(entry.mac.map { "Connect to \($0.name)" } ?? "Open Drift")
            } else if family == .accessoryRectangular {
                VStack(alignment: .leading, spacing: 1) {
                    Label(entry.mac?.name ?? "Drift", systemImage: "laptopcomputer").font(.headline)
                    if let last = entry.mac?.last {
                        Text("\(entry.metric.title)  \(entry.metric.formatted(last.sample))")
                        stamp(last.date)
                    } else {
                        Text(entry.mac == nil ? "Pair a Mac" : "Connect").font(.caption)
                    }
                }
            } else if let mac = entry.mac {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 7) {
                            DriftLogo().frame(width: 17, height: 17).widgetAccentable()
                            Text(mac.name).font(.subheadline.bold()).lineLimit(1)
                        }
                        Spacer(minLength: 1)
                        if let last = mac.last {
                            featured(last)
                            Spacer(minLength: 1)
                            stamp(last.date)
                        } else {
                            Image(systemName: "laptopcomputer").font(.title).foregroundStyle(Color.signal)
                            Text("Connect").font(.headline)
                            Text("Open in Drift").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if family == .systemMedium {
                        Divider().overlay(.white.opacity(0.12))
                        VStack(alignment: .leading, spacing: 5) {
                            if let last = mac.last {
                                Link(destination: WidgetLink.activity.url(for: mac.id)) {
                                    VStack(spacing: 6) {
                                        ForEach(MacMetric.allCases.filter { $0 != entry.metric }) { metric in
                                            HStack(spacing: 4) {
                                                Image(systemName: metric.symbol).frame(width: 16).foregroundStyle(metric.color)
                                                Text(metric.title).foregroundStyle(.secondary)
                                                Spacer(minLength: 2)
                                                Text(metric.formatted(last.sample)).fontWeight(.semibold)
                                            }
                                        }
                                    }
                                    .font(.caption)
                                }
                            } else {
                                Text("Enable Show system activity in Drift Host to see readings.").font(.caption).lineLimit(3)
                            }
                            Spacer(minLength: 1)
                            Link(destination: WidgetLink.connect.url(for: mac.id)) {
                                Label("Connect", systemImage: "arrow.up.right")
                                    .font(.caption.bold()).frame(maxWidth: .infinity, minHeight: 30)
                                    .background(Color.signal.opacity(0.17), in: .capsule)
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .foregroundStyle(background ? Color.white : .primary)
                .widgetAccentable()
            } else {
                VStack(alignment: .leading, spacing: 7) {
                    DriftLogo().frame(width: 28, height: 28)
                    Text("Drift").font(.headline)
                    Text("Open Drift to choose a saved Mac.").font(.caption).lineLimit(3).foregroundStyle(.secondary)
                }
                .foregroundStyle(background ? Color.white : .primary)
            }
        }
        .lineLimit(1).minimumScaleFactor(0.72)
        .privacySensitive()
        .widgetURL(entry.mac.map { WidgetLink.connect.url(for: $0.id) })
    }

    private func stamp(_ date: Date) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "clock")
            Text(date.formatted(date: .numeric, time: .shortened))
        }
        .font(.caption2.weight(.medium)).opacity(0.79)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Last reading \(date.formatted())")
    }

    private func featured(_ reading: SystemReading) -> some View {
        let metric = entry.metric
        return HStack(spacing: 5) {
            VStack(alignment: .leading, spacing: 1) {
                Text(metric.title).font(.caption.weight(.semibold)).foregroundStyle(metric.color)
                Text(metric.formatted(reading.sample))
                    .font(.system(size: 31, weight: .semibold, design: .rounded)).monospacedDigit()
            }
            Spacer(minLength: 0)
            ZStack {
                if metric == .cpu || metric == .memory, let percent = metric.value(reading.sample) {
                    Circle().stroke(metric.color.opacity(0.18), lineWidth: 4)
                    Circle().trim(from: 0, to: percent / 100)
                        .stroke(metric.color, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                } else {
                    Circle().fill(metric.color.opacity(0.13))
                }
                Image(systemName: metric.symbol).font(.subheadline.weight(.medium)).foregroundStyle(metric.color)
            }
            .frame(width: 37, height: 37).padding(2).accessibilityHidden(true)
        }
    }
}
