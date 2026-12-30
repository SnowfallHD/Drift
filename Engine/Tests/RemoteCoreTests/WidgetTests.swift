import Foundation
import RemoteCore
import Testing

@Test func strictWidgetLinks() throws {
    let id = UUID()
    for action in WidgetLink.allCases {
        let link = action.url(for: id)
        let result = try #require(WidgetLink.parse(link))
        #expect(result.id == id && result.action == action)
    }
    for bad in ["other://connect/\(id)", "drift://connect", "drift://connect/bad/\(id)",
                "drift://user@connect/\(id)", "drift://connect/\(id)?mac=other",
                "drift://connect/\(id)#secret", "drift://connect:9080/\(id)", "drift://wake/\(id)"] {
        let url = try #require(URL(string: bad))
        #expect(WidgetLink.parse(url) == nil)
    }
}

@Test func widgetSnapshotIncludesOnlySummaryAndPinnedSelection() throws {
    let sample = SystemSample(cpuPercent: 10, memoryUsed: 20, memoryTotal: 40, thermal: .nominal,
                              batteryCelsius: nil, watts: nil, batteryPercent: nil, externalPower: nil)
    let mac = WidgetMac(id: UUID(), name: "Studio", last: SystemReading(date: Date(timeIntervalSince1970: 1), sample: sample))
    let other = WidgetMac(id: UUID(), name: "Desk")
    let data = try JSONEncoder().encode(mac)
    let keys = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(Set(keys.keys) == ["id", "name", "last"])
    #expect(try JSONDecoder().decode(WidgetMac.self, from: data) == mac)
    #expect(WidgetMac.select(id: nil, in: [mac, other]) == mac)
    #expect(WidgetMac.select(id: mac.id, in: [other, mac]) == mac)
    #expect(WidgetMac.select(id: mac.id, in: [other]) == nil)
}
