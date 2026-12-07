import Foundation

extension Trip {
    static func tokyoExample(now: Date = .now) -> Self {
        let zone = "Asia/Tokyo"
        let today = TravelDay(now, in: zone.travelZone)
        var trip = Trip(title: "东京漫游", destination: "东京，日本",
                        start: today, end: today.adding(2), zoneID: zone,
                        cover: "TokyoCover", isExample: true)

        trip.overview = TripOverview(
            origin: TravelPlace(name: "东京站", latitude: 35.68124, longitude: 139.76713, zoneID: zone),
            destination: TravelPlace(name: "东京", latitude: 35.68124, longitude: 139.76713, zoneID: zone),
            originZoneID: zone
        )
        let points: [String: (Double, Double)] = [
            "浅草寺": (35.71477, 139.79667), "表参道": (35.66521, 139.71239),
            "东京塔": (35.65858, 139.74543), "明治神宫": (35.67640, 139.69933),
            "涩谷站": (35.65803, 139.70164)
        ]

        func stop(_ title: String, _ kind: StopKind, _ day: Int, _ hour: Int,
                  _ minute: Int, _ place: String, _ address: String) -> Stop {
            let date = today.adding(day)
            var item = Stop(day: date, zoneID: zone)
            item.title = title
            item.kind = kind
            item.start = date.at(hour: hour, minute: minute, in: zone.travelZone)
            item.place = place
            item.address = address
            if let point = points[place] {
                item.mappedPlace = TravelPlace(name: place, address: address, latitude: point.0,
                                               longitude: point.1, zoneID: zone)
            }
            return item
        }

        var lunch = stop("表参道午餐", .dining, 0, 13, 0, "表参道",
                         "表参道，东京都涩谷区神宫前")
        lunch.notes = "示例预约。请将实际餐厅地址和确认截图存入你自己的旅行。"
        lunch.bookingCode = "DEMO-1048"
        lunch.reminders = [TripReminder(label: "出发", minutesBefore: 45)]
        var unscheduled = Stop(day: today, zoneID: zone)
        unscheduled.title = "逛代官山书店"
        unscheduled.place = "代官山 T-SITE"
        unscheduled.mappedPlace = TravelPlace(name: unscheduled.place, latitude: 35.64887,
                                               longitude: 139.69969, zoneID: zone)
        trip.stops = [
            stop("浅草寺晨间散步", .sight, 0, 9, 30, "浅草寺", "2 Chome-3-1 Asakusa, Taito City, Tokyo"),
            lunch,
            stop("东京塔夜景", .sight, 0, 18, 30, "东京塔", "4 Chome-2-8 Shibakoen, Minato City, Tokyo"),
            unscheduled,
            stop("明治神宫", .sight, 1, 10, 0, "明治神宫", "1-1 Yoyogikamizonocho, Shibuya City, Tokyo"),
            stop("涩谷街头漫步", .sight, 1, 15, 0, "涩谷站", "Shibuya Station, Tokyo"),
            stop("酒店退房", .hotel, 2, 11, 0, "新宿", "")
        ]
        trip.checklist = [
            ChecklistItem(title: "确认交通和住宿", group: .preparation, done: true),
            ChecklistItem(title: "准备境外网络", group: .preparation),
            ChecklistItem(title: "护照及签证", group: .documents, done: true),
            ChecklistItem(title: "旅行保险", group: .documents),
            ChecklistItem(title: "充电器与转换插头", group: .packing)
        ]
        return trip
    }
}

