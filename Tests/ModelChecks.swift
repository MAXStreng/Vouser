import Foundation

@main
enum ModelChecks {
    static func main() throws {
        let tokyo = "Asia/Tokyo"
        let losAngeles = "America/Los_Angeles"
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let day = TravelDay(now, in: tokyo.travelZone).adding(1)
        var trip = Trip(title: "东京", destination: "日本", start: day, end: day.adding(2), zoneID: tokyo)
        precondition(trip.days == [day, day.adding(1), day.adding(2)])

        var lunch = Stop(day: day, zoneID: tokyo)
        lunch.title = "午餐"
        let firstStart = day.at(hour: 13, in: tokyo.travelZone)
        lunch.start = firstStart
        let relative = TripReminder(label: "出发", minutesBefore: 45)
        let fixed = TripReminder(label: "准备", kind: .fixed, fixedDate: day.at(hour: 8, in: tokyo.travelZone))
        lunch.reminders = [relative, fixed]
        trip.save(lunch)
        precondition(trip.nextStop(after: now)?.id == lunch.id)
        let original = ReminderRequest.upcoming(in: [trip], after: now)
        precondition(original.count == 2)
        precondition(original.last?.fireDate == firstStart.addingTimeInterval(-2700))

        lunch.day = day.adding(1)
        let moved = lunch.day.at(hour: 13, in: tokyo.travelZone)
        lunch.start = moved
        trip.save(lunch)
        let updated = ReminderRequest.upcoming(in: [trip], after: now)
        precondition(updated.map(\.id) == original.map(\.id))
        precondition(updated.first?.fireDate == fixed.fixedDate)
        precondition(updated.last?.fireDate == moved.addingTimeInterval(-2700))

        var flight = Stop(day: day, zoneID: losAngeles)
        flight.title = "飞往东京"
        flight.kind = .flight
        flight.start = day.at(hour: 12, in: losAngeles.travelZone)
        flight.arrivalZoneID = tokyo
        flight.arrival = day.adding(1).at(hour: 17, in: tokyo.travelZone)
        precondition(flight.arrival! > flight.start!)
        precondition(flight.arrivalLabel?.hasSuffix("17:00") == true)
        precondition(flight.arrivalLabel?.contains("日") == true)
        trip.save(flight)

        var unscheduled = Stop(day: day, zoneID: tokyo)
        unscheduled.title = "买纪念品"
        trip.save(unscheduled)
        var another = Stop(day: day, zoneID: tokyo)
        another.title = "散步"
        trip.save(another)
        trip.moveStop(another.id, by: -1)
        precondition(trip.stops(on: day, timed: false).map(\.id) == [another.id, unscheduled.id])
        precondition(trip.stops(on: day, timed: true).map(\.id) == [flight.id])

        let bytes = Data([4, 9, 2])
        lunch.tickets = [Ticket(title: "预订票券", image: bytes)]
        trip.save(lunch)
        let decoded = try JSONDecoder().decode(Trip.self, from: JSONEncoder().encode(trip))
        precondition(decoded.stops.first { $0.id == lunch.id }?.tickets.first?.image == bytes)
        trip.stops.removeAll { $0.id == lunch.id }
        precondition(ReminderRequest.upcoming(in: [trip], after: now).isEmpty)
        precondition(ReminderRequest.upcoming(in: [.tokyoExample(now: now)], after: now).isEmpty)

        let transition = TravelDay(ISO8601DateFormatter().date(from: "2027-03-14T17:00:00Z")!,
                                   in: losAngeles.travelZone)
        let afterTransition = transition.at(hour: 9, in: losAngeles.travelZone)
        precondition(TravelDay.calendar(losAngeles.travelZone).component(.hour, from: afterTransition) == 9)
        var wizard = TripWizardDraft(now: now, zone: losAngeles.travelZone)
        wizard.trip.title = "  冬日东京  "
        wizard.trip.zoneID = tokyo
        wizard.trip.overview?.origin = TravelPlace(name: "洛杉矶", zoneID: losAngeles)
        wizard.trip.overview?.destination = TravelPlace(name: "东京", zoneID: tokyo)
        wizard.boardingOrigin = TravelPlace(name: "洛杉矶国际机场", latitude: 33.94, longitude: -118.41, zoneID: losAngeles)
        wizard.boardingDestination = TravelPlace(name: "羽田机场", latitude: 35.55, longitude: 139.78, zoneID: tokyo)
        wizard.selectedMode = .flight
        wizard.service = " NH105 "
        wizard.departure = wizard.trip.start.at(hour: 12, in: losAngeles.travelZone)
        wizard.arrival = wizard.trip.start.adding(1).at(hour: 17, in: tokyo.travelZone)
        wizard.transportReminderMinutes = 240
        wizard.enableLive = true
        wizard.transportLiveMinutes = 180
        let persisted = try JSONDecoder().decode(TripWizardDraft.self, from: JSONEncoder().encode(wizard))
        let created = persisted.finishedTrip()
        precondition(created.title == "冬日东京" && created.destination == "东京")
        let first = created.stops[0]
        precondition(first.id == wizard.segmentID && first.journey?.service == "NH105")
        precondition(first.navigablePlace.latitude == 33.94)
        precondition(first.arrivalLabel?.contains("日") == true)
        precondition(first.liveActivationDate == wizard.departure.addingTimeInterval(-3 * 3600))
        precondition(first.reminders.first?.fireDate(for: first) == wizard.departure.addingTimeInterval(-4 * 3600))

        var conflict = Stop(day: first.day, zoneID: first.zoneID)
        conflict.start = first.start?.addingTimeInterval(3600)
        precondition(created.conflicts(with: conflict).map(\.id) == [first.id])
        conflict.start = first.arrival
        precondition(created.conflicts(with: conflict).isEmpty)
        wizard.planTransportTime = false
        precondition(wizard.finishedTrip().stops.first?.start == nil)
        precondition(wizard.finishedTrip().stops.first?.reminders.isEmpty == true)

        var mapTrip = Trip(start: day, end: day, zoneID: tokyo)
        mapTrip.overview = TripOverview(destination: TravelPlace(name: "起点", latitude: 35.0, longitude: 139.0), originZoneID: tokyo)
        var far = Stop(day: day, zoneID: tokyo)
        far.mappedPlace = TravelPlace(name: "远", latitude: 35.5, longitude: 139.0)
        var near = Stop(day: day, zoneID: tokyo)
        near.mappedPlace = TravelPlace(name: "近", latitude: 35.1, longitude: 139.0)
        mapTrip.stops = [far, unscheduled, near]
        let suggestion = mapTrip.suggestedUntimedOrder(on: day)
        precondition(suggestion == [near.id, unscheduled.id, far.id])
        mapTrip.applyUntimedOrder(suggestion, on: day)
        precondition(mapTrip.stops.map(\.id) == suggestion)

        var legacy = try JSONSerialization.jsonObject(with: JSONEncoder().encode(decoded)) as! [String: Any]
        for key in ["coverImage", "coverTheme", "overview"] { legacy.removeValue(forKey: key) }
        legacy["stops"] = (legacy["stops"] as! [[String: Any]]).map { oldStop in
            var stop = oldStop
            for key in ["mappedPlace", "journey", "durationMinutes", "liveLeadMinutes"] { stop.removeValue(forKey: key) }
            return stop
        }
        let oldTrip = try JSONDecoder().decode(Trip.self, from: JSONSerialization.data(withJSONObject: legacy))
        precondition(oldTrip.id == decoded.id && oldTrip.stops.count == decoded.stops.count)
        var customWizard = persisted
        customWizard.transportReminderMinutes = 45
        customWizard.transportCustomReminder = true
        let customTrip = customWizard.finishedTrip()
        let customTripRoundTrip = try JSONDecoder().decode(Trip.self, from: JSONEncoder().encode(customTrip))
        precondition(customTripRoundTrip.stops.first?.reminders.first?.customLeadTime == true)
        precondition(customTripRoundTrip.stops.first?.reminders.first?.minutesBefore == 45)
        precondition(oldTrip.stops.flatMap(\.reminders).allSatisfy { $0.customLeadTime == nil })
        print("Vouser model checks passed")
    }
}

