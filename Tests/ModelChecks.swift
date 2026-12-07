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
        print("Vouser model checks passed")
    }
}

