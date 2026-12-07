import ActivityKit
import Foundation

struct TripCountdownAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        let title: String
        let subtitle: String
        let icon: String
        let windowStart: Date
        let eventTime: Date
        let timeLabel: String
        let isTransport: Bool
    }

    let stopID: UUID

    var detailURL: URL? { URL(string: "vouser://stop/\(stopID.uuidString)") }
}

