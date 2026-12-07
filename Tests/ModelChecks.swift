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
        let sampleLookup = """
        {"features":[
            {"geometry":{"type":"Point","coordinates":[139.7658,35.6820]},
             "properties":{"name":"東京駅","city":"東京","country":"Japan"}},
            {"geometry":{"type":"Polygon","coordinates":[[[2,48],[3,49],[2,48]]]},
             "properties":{"name":"Unsupported geometry"}},
            {"geometry":{"type":"Point","coordinates":[190,35]},"properties":{"name":"Invalid"}}
        ]}
        """
        let search = try JSONDecoder().decode(PhotonPlaceResults.self, from: Data(sampleLookup.utf8)).places
        precondition(search.count == 1 && search.first?.label == "東京駅")
        precondition(search.first?.latitude == 35.682 && search.first?.longitude == 139.7658)
        precondition(search.first?.source == .openStreetMap)
        precondition(search.first?.address == "東京, Japan")
        if case .point(let place) = PlaceCoordinateInput.parse("48.85826， 2.2945", name: "Eiffel Tower") {
            precondition(place.name == "Eiffel Tower" && place.latitude == 48.85826 && place.longitude == 2.2945)
        } else { preconditionFailure("A coordinate pair should select a local pin") }
        if case .outOfRange = PlaceCoordinateInput.parse("91, 2") {} else {
            preconditionFailure("Invalid numeric coordinates should not be sent to place search")
        }
        if case .text = PlaceCoordinateInput.parse("Tokyo, Japan") {} else {
            preconditionFailure("Place names should be searched normally")
        }
        let sample = Trip.tokyoExample(now: now)
        var pinnedEarly = Trip(title: "先置顶", start: day, end: day, zoneID: tokyo)
        var pinnedLater = Trip(title: "后置顶", start: day.adding(2), end: day.adding(2), zoneID: tokyo)
        pinnedEarly.pinnedAt = now
        pinnedLater.pinnedAt = now.addingTimeInterval(60)
        let unpinnedEarly = Trip(title: "最早行程", start: day.adding(-1), end: day, zoneID: tokyo)
        let ordered = [sample, pinnedEarly, unpinnedEarly, pinnedLater].sorted(by: Trip.comesBeforeInList)
        precondition(ordered.map(\.id) == [pinnedLater.id, pinnedEarly.id, unpinnedEarly.id, sample.id])
        let reopened = try JSONDecoder().decode(Trip.self, from: JSONEncoder().encode(pinnedLater))
        precondition(reopened.pinnedAt == pinnedLater.pinnedAt)
        pinnedLater.pinnedAt = nil
        let unpinned = [pinnedLater, unpinnedEarly].sorted(by: Trip.comesBeforeInList)
        precondition(unpinned.first?.id == unpinnedEarly.id)
        precondition(oldTrip.pinnedAt == nil)
        var returned = try JSONDecoder().decode(Trip.self, from: JSONEncoder().encode(customTrip))
        let activeReminders = ReminderRequest.upcoming(in: [returned], after: now)
        precondition(returned.schedulesAlerts && !activeReminders.isEmpty)
        returned.returnedAt = now
        let archived = try JSONDecoder().decode(Trip.self, from: JSONEncoder().encode(returned))
        precondition(archived.isHistorical && archived.returnedAt == now && !archived.schedulesAlerts)
        precondition(ReminderRequest.upcoming(in: [archived], after: now).isEmpty)
        returned.returnedAt = nil
        precondition(returned.id == archived.id && returned.schedulesAlerts && !returned.isHistorical)
        precondition(returned.start == archived.start && returned.end == archived.end)
        precondition(ReminderRequest.upcoming(in: [returned], after: now) == activeReminders)
        precondition(!oldTrip.isHistorical)
        var rankedCurrent = unpinnedEarly
        rankedCurrent.listPosition = 1
        var rankedOther = pinnedLater
        rankedOther.listPosition = 0
        var rankedHistory = archived
        rankedHistory.listPosition = 0
        let manualOrder = [rankedCurrent, rankedOther, rankedHistory, pinnedEarly].sorted(by: Trip.comesBeforeInList)
        precondition(manualOrder.map(\.id) == [pinnedEarly.id, rankedOther.id, rankedCurrent.id, rankedHistory.id])
        let reopenedRank = try JSONDecoder().decode(Trip.self, from: JSONEncoder().encode(rankedOther))
        precondition(reopenedRank.listGroup == .current && reopenedRank.listPosition == 0)
        precondition(oldTrip.listPosition == nil)
        let legacyItem = """
        {"id":"3E057E81-240A-4C9D-8B29-A8E37FBE5F51","title":"护照","group":"documents","done":false}
        """
        var passport = try JSONDecoder().decode(ChecklistItem.self, from: Data(legacyItem.utf8))
        let transfer = ChecklistItem(title: "确认换乘", group: .custom, savedPhase: .duringTrip,
                                     customGroupTitle: " 当天交通 ")
        precondition(passport.phase == .beforeDeparture && passport.groupTitle == "证件与资料")
        precondition(transfer.phase == .duringTrip && transfer.groupTitle == "当天交通")
        precondition(ChecklistProgress([]).allDone == false)
        precondition(ChecklistProgress([transfer]).suggestedScope == .duringTrip)
        precondition(ChecklistProgress([passport, transfer]).suggestedScope == .beforeDeparture)
        passport.done = true
        precondition(ChecklistProgress([passport, transfer]).suggestedScope == .duringTrip)
        precondition(ChecklistProgress([passport, transfer]).fraction == 0.5)
        var checkedTransfer = transfer
        checkedTransfer.done = true
        precondition(ChecklistProgress([passport, checkedTransfer]).suggestedScope == .all)
        precondition(ChecklistProgress([passport, checkedTransfer]).allDone)

        var checklistTrip = created
        checklistTrip.checklist = [transfer]
        checklistTrip.addPreparationTemplate(.documents)
        let withTemplates = checklistTrip.checklist.count
        checklistTrip.addPreparationTemplate(.documents)
        precondition(checklistTrip.checklist.count == withTemplates)
        precondition(checklistTrip.checklist.filter { $0.phase == .duringTrip }.map(\.id) == [transfer.id])
        let reopenedChecklist = try JSONDecoder().decode(Trip.self, from: JSONEncoder().encode(checklistTrip))
        precondition(reopenedChecklist.checklist.first?.customGroupTitle == " 当天交通 ")
        precondition(created.checklist.isEmpty)

        var checklistDraft = persisted
        checklistDraft.flowStep = "checklist"
        checklistDraft.trip.checklist = [transfer]
        let resumed = try JSONDecoder().decode(TripWizardDraft.self, from: JSONEncoder().encode(checklistDraft))
        precondition(resumed.flowStep == "checklist")
        precondition(resumed.finishedTrip().checklist.map(\.id) == [transfer.id])
        print("Vouser model checks passed")
    }
}

