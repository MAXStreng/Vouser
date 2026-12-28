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

        let afternoon = day.at(hour: 17, minute: 5, in: tokyo.travelZone)
        precondition(afternoon.travelText("HH:mm", in: tokyo.travelZone, language: .english, clock: .twentyFourHour) == "17:05")
        let twelveHourTime = afternoon.travelText("HH:mm", in: tokyo.travelZone, language: .english, clock: .twelveHour)
        precondition(twelveHourTime.contains("5:05") && twelveHourTime.contains("PM"))
        precondition(TravelDistance.metric.text(meters: 1500, locale: Locale(identifier: "en_US")) == "1.5 km")
        precondition(TravelDistance.imperial.text(meters: 1609.344, locale: Locale(identifier: "en_US")) == "1.0 mi")

        var lunch = Stop(day: day, zoneID: tokyo)
        lunch.title = "午餐"
        let firstStart = day.at(hour: 13, in: tokyo.travelZone)
        lunch.start = firstStart
        let relative = TripReminder(label: "出发", minutesBefore: 45)
        let fixed = TripReminder(label: "准备", kind: .fixed, fixedDate: day.at(hour: 8, in: tokyo.travelZone))
        lunch.reminders = [relative, fixed]
        trip.save(lunch)
        precondition(trip.nextStop(after: now)?.id == lunch.id)
        let activeCountdown = Stop.countdownPriority(window: now.addingTimeInterval(-60), event: firstStart, retry: false, now: now)
        let futureRetry = Stop.countdownPriority(window: now.addingTimeInterval(30), event: firstStart, retry: true, now: now)
        precondition(activeCountdown < futureRetry)
        let urgentCountdown = Stop.countdownPriority(window: now, event: now.addingTimeInterval(45), retry: false, now: now)
        precondition(urgentCountdown < activeCountdown)
        var timedStop = lunch
        timedStop.liveLeadMinutes = 30
        precondition(timedStop.liveActivationDate == firstStart.addingTimeInterval(-1800))
        precondition(timedStop.reminders.first?.fireDate(for: timedStop) == firstStart.addingTimeInterval(-2700))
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

        var planning = trip
        planning.reschedule(flight.id, at: nil)
        precondition(planning.stops(on: day, timed: false).contains { $0.id == flight.id && $0.arrival == nil })
        let newDeparture = day.adding(1).at(hour: 14, in: flight.zone)
        planning.reschedule(flight.id, at: newDeparture)
        let rescheduled = planning.stops(on: day.adding(1), timed: true).first { $0.id == flight.id }
        precondition(rescheduled?.arrival == newDeparture.addingTimeInterval(flight.arrival!.timeIntervalSince(flight.start!)))
        var booking = lunch
        booking.notes = "需提前买票"
        planning.syncMemo(for: booking)
        planning.syncMemo(for: booking)
        precondition(planning.checklist.filter { $0.sourceStopID == booking.id }.count == 1)
        booking.notes = "改为提前预约"
        planning.save(booking)
        precondition(planning.checklist.first { $0.sourceStopID == booking.id }?.title == "午餐 · 改为提前预约")

        var finished = lunch
        finished.completedAt = now
        finished.liveLeadMinutes = 15
        planning.save(finished)
        precondition(planning.nextStop(after: now)?.id != finished.id)
        precondition(!ReminderRequest.upcoming(in: [planning], after: now).contains { $0.stopID == finished.id })
        precondition(finished.liveActivationDate == nil)
        let gap = DateInterval(start: firstStart, duration: 3600)
        finished.durationMinutes = 45
        precondition(finished.availableStarts(in: gap)?.upperBound == firstStart.addingTimeInterval(900))
        finished.durationMinutes = 61
        precondition(finished.availableStarts(in: gap) == nil)

        var overnightTrip = Trip(title: "跨时区行程", destination: "东京",
                                 start: day, end: day.adding(2), zoneID: tokyo)
        let followingDay = day.adding(1)
        let window = DateInterval(start: followingDay.at(hour: 8, in: tokyo.travelZone),
                                  end: followingDay.at(hour: 17, in: tokyo.travelZone))
        var overnightFlight = flight
        overnightFlight.arrival = followingDay.at(hour: 10, in: tokyo.travelZone)
        overnightTrip.save(overnightFlight)
        var overnightActivity = Stop(day: day, zoneID: tokyo)
        overnightActivity.start = day.at(hour: 23, in: tokyo.travelZone)
        overnightActivity.durationMinutes = 12 * 60
        overnightTrip.save(overnightActivity)
        var appointment = Stop(day: followingDay, zoneID: tokyo)
        appointment.start = followingDay.at(hour: 13, in: tokyo.travelZone)
        overnightTrip.save(appointment)
        precondition(overnightTrip.gaps(in: window) == [
            DateInterval(start: followingDay.at(hour: 11, in: tokyo.travelZone), end: appointment.start!),
            DateInterval(start: followingDay.at(hour: 13, minute: 1, in: tokyo.travelZone), end: window.end)
        ])
        overnightActivity.durationMinutes = 24 * 60
        overnightTrip.save(overnightActivity)
        precondition(overnightTrip.gaps(in: window).isEmpty)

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
        let folder = URL(fileURLWithPath: "Vouser/GeoData", isDirectory: true)
        let cities = try WorldCityCatalog(data: Data(contentsOf: folder.appendingPathComponent("WorldCities.json")))
        for name in ["悉尼", "Sydney"] {
            let matches = cities.find(name, country: "AU")
            precondition(matches.hasExactMatch && matches.canonicalName == "Sydney")
            precondition(matches.places.first?.zoneID == "Australia/Sydney")
        }
        precondition(cities.find("東京", country: "JP").places.first?.zoneID == "Asia/Tokyo")
        precondition(cities.find("뉴욕", country: "US").places.first?.zoneID == "America/New_York")
        let jpCities = cities.topCities(in: "JP", limit: 3)
        precondition(!jpCities.isEmpty && jpCities.allSatisfy { $0.countryCode == "JP" })
        let auCities = cities.topCities(in: "AU", limit: 3)
        precondition(!auCities.isEmpty && auCities.allSatisfy { $0.countryCode == "AU" })
        if let jpBounds = cities.countryBounds(for: "JP") {
            precondition((jpBounds.minLatitude...jpBounds.maxLatitude).contains(35.68))
            precondition((jpBounds.minLongitude...jpBounds.maxLongitude).contains(139.76))
            precondition(abs(jpBounds.anchorLatitude - 35.69) < 0.2 && abs(jpBounds.anchorLongitude - 139.69) < 0.2)
        } else {
            preconditionFailure("Expected country bounds for JP")
        }
        if let auBounds = cities.countryBounds(for: "AU") {
            precondition((auBounds.minLatitude...auBounds.maxLatitude).contains(-33.86))
            precondition((auBounds.minLongitude...auBounds.maxLongitude).contains(151.20))
            precondition(abs(auBounds.anchorLatitude - (-33.87)) < 0.2 && abs(auBounds.anchorLongitude - 151.21) < 0.2)
        } else {
            preconditionFailure("Expected country bounds for AU")
        }

        let timezoneData = try Data(contentsOf: folder.appendingPathComponent("WorldTimeZones.bin"))
        guard let zones = WorldTimeZoneIndex(data: timezoneData) else {
            preconditionFailure("The bundled timezone index could not be read")
        }
        precondition(zones.identifier(latitude: -32.1629594, longitude: 147.0320469) == "Australia/Sydney")
        precondition(zones.identifier(latitude: -31.9523, longitude: 115.8613) == "Australia/Perth")
        precondition(zones.identifier(latitude: -12.4611, longitude: 130.8418) == "Australia/Darwin")
        precondition(zones.identifier(latitude: 27.7172, longitude: 85.324) == "Asia/Kathmandu")
        precondition(zones.identifier(latitude: 91, longitude: 0) == nil)

        let beijing = TravelPlace(name: "北京", latitude: 39.9087, longitude: 116.3975, countryCode: "CN")
        let shanghai = TravelPlace(name: "上海", latitude: 31.2304, longitude: 121.4737, countryCode: "CN")
        let sydney = TravelPlace(name: "悉尼", latitude: -33.8679, longitude: 151.2073, countryCode: "AU")
        precondition(GeographicMapProvider.route(from: beijing, to: shanghai) == .amap)
        precondition(GeographicMapProvider.route(from: sydney, to: sydney) == .tomTom)
        precondition(GeographicMapProvider.route(from: beijing, to: sydney) == .tomTom)
        precondition(GeographicMapProvider.country("JP") == .tomTom)
        precondition(GeographicMapProvider.place(TravelPlace(name: "浅草寺", source: .amapGlobal)) == .tomTom)
        var mapSources = MapSourceOptions()
        precondition(mapSources.mainlandAppleMap)
        precondition(!mapSources.mainlandAmapMap)
        precondition(!mapSources.globalTomTomMap)
        precondition(!mapSources.globalAmapMap)
        precondition(mapSources.globalAppleMap)
        precondition(!mapSources.vouserMainlandMap)
        precondition(!mapSources.vouserGlobalMap)
        precondition(mapSources.mainlandAppleRoute)
        precondition(!mapSources.mainlandAmapRoute)
        precondition(!mapSources.globalTomTomRoute)
        precondition(!mapSources.globalAmapRoute)
        precondition(mapSources.globalAppleRoute)
        precondition(!mapSources.vouserMainlandRoute)
        precondition(!mapSources.vouserGlobalRoute)
        precondition(mapSources.routeSources(mainland: true).isEmpty)
        precondition(mapSources.routeSources(mainland: false).isEmpty)
        mapSources.vouserMainlandRoute = true
        mapSources.vouserGlobalRoute = true
        precondition(mapSources.routeSources(mainland: true)
            == [MapCommercialSource(provider: .amap, usesVouserKeys: true)])
        precondition(mapSources.routeSources(mainland: false)
            == [MapCommercialSource(provider: .tomTom, usesVouserKeys: true)])
        mapSources.mainlandAmapMap = true
        mapSources.globalAmapMap = true
        precondition(mapSources.routeSources(mainland: true)
            == [MapCommercialSource(provider: .amap, usesVouserKeys: true)])
        precondition(mapSources.routeSources(mainland: false)
            == [MapCommercialSource(provider: .tomTom, usesVouserKeys: true)])
        mapSources.mainlandAmapRoute = true
        mapSources.globalAmapRoute = true
        precondition(mapSources.routeSources(mainland: true)
            == [MapCommercialSource(provider: .amap, usesVouserKeys: true),
                MapCommercialSource(provider: .amap, usesVouserKeys: false)])
        precondition(mapSources.routeSources(mainland: false)
            == [MapCommercialSource(provider: .amapGlobal, usesVouserKeys: false),
                MapCommercialSource(provider: .tomTom, usesVouserKeys: true)])
        mapSources.vouserMainlandRoute = false
        mapSources.vouserGlobalRoute = false
        precondition(mapSources.routeSources(mainland: true)
            == [MapCommercialSource(provider: .amap, usesVouserKeys: false)])
        precondition(mapSources.routeSources(mainland: false)
            == [MapCommercialSource(provider: .amapGlobal, usesVouserKeys: false)])
        mapSources.globalTomTomRoute = true
        precondition(mapSources.routeSources(mainland: false)
            == [MapCommercialSource(provider: .amapGlobal, usesVouserKeys: false),
                MapCommercialSource(provider: .tomTom, usesVouserKeys: false)])
        let savedSources = try JSONDecoder().decode(MapSourceOptions.self, from: JSONEncoder().encode(mapSources))
        precondition(savedSources.globalAmapMap && savedSources.globalAmapRoute)
        precondition(savedSources.routeSources(mainland: false)
            == [MapCommercialSource(provider: .amapGlobal, usesVouserKeys: false),
                MapCommercialSource(provider: .tomTom, usesVouserKeys: false)])
        let legacySources = Data(#"{"mainlandApple":true,"mainlandAmap":true,"globalTomTom":false,"globalAmap":true}"#.utf8)
        let migratedSources = try JSONDecoder().decode(MapSourceOptions.self, from: legacySources)
        precondition(migratedSources.mainlandAmapMap && migratedSources.mainlandAmapRoute)
        precondition(!migratedSources.globalTomTomMap && !migratedSources.globalTomTomRoute)
        precondition(migratedSources.globalAmapMap && migratedSources.globalAmapRoute)
        precondition(migratedSources.mainlandAppleRoute)
        precondition(!migratedSources.globalAppleMap)
        precondition(!migratedSources.globalAppleRoute)
        precondition(!migratedSources.vouserMainlandMap && !migratedSources.vouserGlobalMap)
        precondition(!migratedSources.vouserMainlandRoute && !migratedSources.vouserGlobalRoute)
        let input = MainlandMapCoordinates.Point(latitude: 39.9087, longitude: 116.3975)
        let gcj = MainlandMapCoordinates.toGCJ(input)
        precondition(abs(gcj.longitude - input.longitude) > 0.001)
        let restoredCoordinate = MainlandMapCoordinates.toWGS(gcj)
        precondition(abs(restoredCoordinate.longitude - input.longitude) < 0.000001)
        precondition(abs(restoredCoordinate.latitude - input.latitude) < 0.000001)
        precondition(beijing.amapDirectionsURL(from: shanghai, mode: "transit")?.absoluteString.contains("mode=bus") == true)
        precondition(sydney.googleDirectionsURL(mode: "transit")?.absoluteString.contains("travelmode=transit") == true)

        let oneDegreeA = TravelPlace(name: "A", latitude: 35.0, longitude: 139.0)
        let oneDegreeB = TravelPlace(name: "B", latitude: 36.0, longitude: 139.0)
        if let meters = oneDegreeA.approximateDistance(to: oneDegreeB) {
            precondition(meters > 110_000 && meters < 112_500)
        } else { preconditionFailure("approximateDistance should return meters") }

        var pastStop = Stop(day: day, zoneID: tokyo)
        pastStop.title = "过去行程"
        pastStop.start = now.addingTimeInterval(-7200)
        pastStop.durationMinutes = 30
        precondition(pastStop.isCompleted(at: now))
        pastStop.manuallyIncomplete = true
        precondition(!pastStop.isCompleted(at: now))
        let roundTrippedPast = try JSONDecoder().decode(Stop.self, from: JSONEncoder().encode(pastStop))
        precondition(!roundTrippedPast.isCompleted(at: now) && roundTrippedPast.manuallyIncomplete == true)
        pastStop.completedAt = now
        pastStop.manuallyIncomplete = nil
        precondition(pastStop.isCompleted(at: now))

        var memoStop = Stop(day: day, zoneID: tokyo)
        memoStop.title = "多条备忘测试"
        memoStop.applyMemoEntries([
            StopMemoEntry(kind: .booking, content: "BK-001"),
            StopMemoEntry(kind: .booking, content: "BK-002"),
            StopMemoEntry(kind: .note, content: "第一条备注"),
            StopMemoEntry(kind: .note, content: "   "),
            StopMemoEntry(kind: .note, content: "第二条备注")
        ])
        precondition(memoStop.bookingEntries.map(\.content) == ["BK-001", "BK-002"])
        precondition(memoStop.noteEntries.map(\.content) == ["第一条备注", "第二条备注"])
        precondition(memoStop.bookingCode == "BK-001")
        let decodedMemoStop = try JSONDecoder().decode(Stop.self, from: JSONEncoder().encode(memoStop))
        precondition(decodedMemoStop.allMemoEntries.count == 4)

        var orderTrip = Trip(title: "排序测试", destination: "东京", start: day, end: day, zoneID: tokyo)
        let t0 = day.at(hour: 9, in: tokyo.travelZone)
        let t1 = day.at(hour: 11, in: tokyo.travelZone)
        let t2 = day.at(hour: 14, in: tokyo.travelZone)
        var stopA = Stop(day: day, zoneID: tokyo); stopA.title = "A"; stopA.start = t0
        var stopB = Stop(day: day, zoneID: tokyo); stopB.title = "B"; stopB.start = t1
        var stopC = Stop(day: day, zoneID: tokyo); stopC.title = "C"; stopC.start = t2
        stopC.kind = .transit; stopC.arrival = t2.addingTimeInterval(3600)
        orderTrip.save(stopA); orderTrip.save(stopB); orderTrip.save(stopC)
        orderTrip.reorderTimedStop(stopA.id, to: 1)
        let afterBAC = orderTrip.stops(on: day, timed: true)
        precondition(afterBAC.map(\.id) == [stopB.id, stopA.id, stopC.id])
        precondition(afterBAC[0].start == t0 && afterBAC[1].start == t1 && afterBAC[2].start == t2)
        orderTrip.reorderTimedStop(stopC.id, to: 0)
        let afterCBA = orderTrip.stops(on: day, timed: true)
        precondition(afterCBA.map(\.id) == [stopC.id, stopB.id, stopA.id])
        precondition(afterCBA[0].start == t0 && afterCBA[0].arrival == t0.addingTimeInterval(3600))
        precondition(afterCBA[1].start == t1 && afterCBA[2].start == t2)
        orderTrip.moveStop(stopB.id, by: -1)
        let afterMoveUp = orderTrip.stops(on: day, timed: true)
        precondition(afterMoveUp.map(\.id) == [stopB.id, stopC.id, stopA.id])
        precondition(afterMoveUp[0].start == t0 && afterMoveUp[1].start == t1 && afterMoveUp[2].start == t2)

        let jpDining = QuickSearchLocalization.keywords(for: .dining, countryCode: "JP")
        precondition(jpDining.local == "レストラン" && jpDining.english == "restaurant" && jpDining.searchTerms == ["レストラン", "restaurant"])
        let krSight = QuickSearchLocalization.keywords(for: .sight, countryCode: "KR")
        precondition(krSight.local == "관광명소" && krSight.english == "tourist attraction")
        let frTransit = QuickSearchLocalization.keywords(for: .transit, countryCode: "FR")
        precondition(frTransit.local == "gare" && frTransit.english == "train station")
        let deAirport = QuickSearchLocalization.keywords(for: .airport, countryCode: "DE")
        precondition(deAirport.local == "Flughafen" && deAirport.english == "airport")
        let twHotel = QuickSearchLocalization.keywords(for: .hotel, countryCode: "TW")
        precondition(twHotel.local == "飯店" && twHotel.english == "hotel")
        let usDining = QuickSearchLocalization.keywords(for: .dining, countryCode: "US")
        precondition(usDining.local == "restaurant" && usDining.searchTerms == ["restaurant"])

        let legacyTicketJSON = """
        {"id":"7E057E81-240A-4C9D-8B29-A8E37FBE5F51","title":"旧版机票","image":"AQID"}
        """
        let legacyTicket = try JSONDecoder().decode(Ticket.self, from: Data(legacyTicketJSON.utf8))
        precondition(legacyTicket.title == "旧版机票")
        precondition(legacyTicket.walletCategoryID == nil && legacyTicket.walletSortOrder == nil)
        precondition(legacyTicket.walletPinnedAt == nil && legacyTicket.walletCode == nil)
        precondition(legacyTicket.walletNote == nil && legacyTicket.walletToneRaw == nil)

        var richTicket = Ticket(title: "新干线车票", image: bytes)
        richTicket.walletCategoryID = WalletCategory.transportID
        richTicket.walletSortOrder = 2
        richTicket.walletPinnedAt = now
        richTicket.walletCode = "EX-8821"
        richTicket.walletNote = "提前15分钟到月台"
        richTicket.walletToneRaw = WalletCardTone.aqua.rawValue
        let decodedRichTicket = try JSONDecoder().decode(Ticket.self, from: JSONEncoder().encode(richTicket))
        precondition(decodedRichTicket.walletCategoryID == WalletCategory.transportID)
        precondition(decodedRichTicket.walletSortOrder == 2 && decodedRichTicket.walletPinnedAt == now)
        precondition(decodedRichTicket.walletCode == "EX-8821")
        precondition(decodedRichTicket.walletNote == "提前15分钟到月台")
        precondition(decodedRichTicket.walletToneRaw == WalletCardTone.aqua.rawValue)

        precondition(WalletCategory.defaultCategoryID(for: .flight) == WalletCategory.transportID)
        precondition(WalletCategory.defaultCategoryID(for: .transit) == WalletCategory.transportID)
        precondition(WalletCategory.defaultCategoryID(for: .hotel) == WalletCategory.hotelID)
        precondition(WalletCategory.defaultCategoryID(for: .sight) == WalletCategory.admissionID)
        precondition(WalletCategory.defaultCategoryID(for: .event) == WalletCategory.admissionID)
        precondition(WalletCategory.defaultCategoryID(for: .dining) == WalletCategory.otherID)
        precondition(WalletCategory.defaultCategoryID(for: .custom) == WalletCategory.otherID)

        var catalog = WalletCategoryCatalog()
        precondition(catalog.categories.count == 6)
        precondition(catalog.categories.map(\.sortOrder) == Array(0..<6))
        precondition(catalog.addCustom(name: "  ", icon: "bag.fill", tone: .amber) == nil)
        guard let shopping = catalog.addCustom(name: " 免税退税 ", icon: "bag.fill", tone: .amber) else {
            preconditionFailure("Expected custom category to be created")
        }
        precondition(shopping.name == "免税退税" && !shopping.isBuiltIn)
        precondition(catalog.categories.count == 7)
        precondition(catalog.categories[catalog.categories.count - 2].id == shopping.id)
        precondition(catalog.categories.last?.id == WalletCategory.otherID)
        precondition(catalog.update(id: shopping.id, name: "购物退税", icon: "creditcard.fill", tone: .violet))
        precondition(catalog.category(for: shopping.id).name == "购物退税")
        precondition(catalog.category(for: shopping.id).tone == .violet)

        catalog.move(fromOffsets: IndexSet(integer: 5), toOffset: 1)
        precondition(catalog.categories[1].id == shopping.id)
        precondition(catalog.categories.map(\.sortOrder) == Array(0..<catalog.categories.count))
        catalog.move(fromOffsets: IndexSet(integer: 0), toOffset: 4)
        precondition(catalog.categories[3].id == WalletCategory.identityID)
        precondition(catalog.categories.map(\.sortOrder) == Array(0..<catalog.categories.count))

        precondition(!catalog.delete(id: WalletCategory.otherID))
        precondition(catalog.delete(id: WalletCategory.insuranceID))
        precondition(catalog.hasMissingBuiltInDefaults)
        precondition(catalog.resolvedCategoryID(nil) == WalletCategory.otherID)
        precondition(catalog.resolvedCategoryID(WalletCategory.insuranceID) == WalletCategory.otherID)
        precondition(catalog.resolvedCategoryID(shopping.id) == shopping.id)

        let encodedCatalog = try JSONEncoder().encode(catalog)
        var restoredCatalog = try JSONDecoder().decode(WalletCategoryCatalog.self, from: encodedCatalog)
        precondition(restoredCatalog.categories.contains(where: { $0.id == shopping.id }))
        restoredCatalog.restoreDefaults()
        precondition(!restoredCatalog.hasMissingBuiltInDefaults)
        precondition(restoredCatalog.categories.contains(where: { $0.id == WalletCategory.insuranceID }))
        precondition(restoredCatalog.categories.contains(where: { $0.id == shopping.id }))
        precondition(restoredCatalog.delete(id: shopping.id))
        precondition(restoredCatalog.resolvedCategoryID(shopping.id) == WalletCategory.otherID)

        let pinnedOlder = WalletCardSortKey(id: "p1", title: "Alpha", added: now, sortOrder: 10, pinnedAt: now)
        let pinnedNewer = WalletCardSortKey(id: "p2", title: "Zeta", added: now.addingTimeInterval(-100), sortOrder: 20, pinnedAt: now.addingTimeInterval(30))
        let unpinnedOrder1 = WalletCardSortKey(id: "u1", title: "Bravo", added: now.addingTimeInterval(-50), sortOrder: 0, pinnedAt: nil)
        let unpinnedOrder2 = WalletCardSortKey(id: "u2", title: "Charlie", added: now.addingTimeInterval(50), sortOrder: 1, pinnedAt: nil)
        let unpinnedNoOrder = WalletCardSortKey(id: "u3", title: "Apple", added: now.addingTimeInterval(100), sortOrder: nil, pinnedAt: nil)

        let manualSorted = [unpinnedNoOrder, pinnedOlder, unpinnedOrder2, unpinnedOrder1, pinnedNewer]
            .sorted { WalletSortMode.manual.comesBefore($0, $1) }
        precondition(manualSorted.map(\.id) == ["p2", "p1", "u1", "u2", "u3"])

        let newestSorted = [unpinnedOrder1, unpinnedNoOrder, pinnedOlder]
            .sorted { WalletSortMode.newest.comesBefore($0, $1) }
        precondition(newestSorted.map(\.id) == ["p1", "u3", "u1"])

        let oldestSorted = [unpinnedNoOrder, unpinnedOrder1, pinnedOlder]
            .sorted { WalletSortMode.oldest.comesBefore($0, $1) }
        precondition(oldestSorted.map(\.id) == ["p1", "u1", "u3"])

        let nameSorted = [unpinnedOrder2, unpinnedNoOrder, unpinnedOrder1, pinnedOlder]
            .sorted { WalletSortMode.name.comesBefore($0, $1) }
        precondition(nameSorted.map(\.id) == ["p1", "u3", "u1", "u2"])

        precondition(OnboardingStep.guidedSteps == [.welcome, .itinerary, .mapLocation, .notifications, .liveActivity, .walletAndTools])
        precondition(OnboardingStep.guidedSteps.count == 6)

        var permissionGate = OnboardingPermissionGate()
        precondition(!permissionGate.allGranted && !permissionGate.canSkip)
        precondition(permissionGate.missingCount == 7 && permissionGate.missingLabels.count == 7)
        for step in OnboardingStep.allCases where step != .ready {
            precondition(!permissionGate.canAdvance(from: step))
        }
        precondition(permissionGate.canAdvance(from: .ready))

        permissionGate.amapConsentGranted = true
        precondition(!permissionGate.canAdvance(from: .welcome))
        permissionGate.termsAccepted = true
        precondition(permissionGate.canAdvance(from: .welcome))
        precondition(!permissionGate.canAdvance(from: .mapLocation))

        permissionGate.calendarFullAccessGranted = true
        precondition(permissionGate.canAdvance(from: .itinerary))

        permissionGate.locationAlwaysGranted = true
        precondition(permissionGate.canAdvance(from: .mapLocation))

        permissionGate.notificationsGranted = true
        precondition(permissionGate.canAdvance(from: .notifications))

        permissionGate.liveActivitiesEnabled = true
        precondition(permissionGate.canAdvance(from: .liveActivity))
        precondition(!permissionGate.canSkip && permissionGate.missingLabels == ["蓝牙"])

        permissionGate.bluetoothGranted = true
        precondition(permissionGate.canAdvance(from: .walletAndTools))
        precondition(permissionGate.allGranted && permissionGate.canSkip)
        precondition(permissionGate.missingCount == 0 && permissionGate.missingLabels.isEmpty)

        // Language & regional formatting checks
        precondition(TravelFormatLanguage.chinese.isEnglish == false)
        precondition(TravelFormatLanguage.english.isEnglish == true)
        precondition(TravelFormatLanguage.chinese.defaultClock == .twentyFourHour)
        precondition(TravelFormatLanguage.english.defaultClock == .twelveHour)
        precondition(TravelFormatLanguage.chinese.defaultDistance == .metric)
        precondition(TravelFormatLanguage.english.defaultDistance == .imperial)
        precondition(L("旅行", "Trips", language: .chinese) == "旅行")
        precondition(L("旅行", "Trips", language: .english) == "Trips")
        precondition(StopKind.flight.label == "航班")

        // Home currency, formatting & FX conversion checks
        precondition(TravelHomeCurrency.defaultCode == "CNY")
        precondition(TravelHomeCurrency.supportedCodes.contains("CNY"))
        precondition(TravelHomeCurrency.supportedCodes.contains("JPY"))
        precondition(TravelHomeCurrency.supportedCodes.contains("USD"))
        precondition(TravelHomeCurrency.displayName(for: "CNY", language: .chinese) == "人民币 (CNY)")
        precondition(TravelHomeCurrency.displayName(for: "CNY", language: .english) == "Chinese Yuan (CNY)")

        let formattedUSD = TravelCurrencyFormat.format(1234.5, currency: "USD", language: .english)
        precondition(formattedUSD.contains("1,234.50"))
        let formattedJPY = TravelCurrencyFormat.format(10000.0, currency: "JPY", language: .chinese)
        precondition(!formattedJPY.contains("."))

        precondition(abs(TravelExchangeRates.convert(100, from: "CNY", to: "CNY") - 100) < 0.0001)
        let jpyToCnyCached = TravelExchangeRates.convert(10000, from: "JPY", to: "CNY", cachedPairs: ["JPY_CNY": 0.05])
        precondition(abs(jpyToCnyCached - 500) < 0.0001)
        let customRates = ["USD": 1.0, "CNY": 7.0, "JPY": 140.0]
        let jpyToCnyCustom = TravelExchangeRates.convert(2000, from: "JPY", to: "CNY", customRatesToUSD: customRates)
        precondition(abs(jpyToCnyCustom - 100) < 0.0001)

        // Travel Ledger book, category/daily rollups, AA & custom splits, settlement checks
        let alice = LedgerMember(name: "Alice", isSelf: true, colorTone: .accent)
        let bob = LedgerMember(name: "Bob", colorTone: .aqua)
        let charlie = LedgerMember(name: "Charlie", colorTone: .violet)
        let dinner = LedgerEntry(
            title: "Sushi",
            amount: 9000,
            currency: "JPY",
            category: .dining,
            date: now,
            paidByMemberID: alice.id,
            participantMemberIDs: [alice.id, bob.id, charlie.id],
            splitMode: .equal
        )
        let train = LedgerEntry(
            title: "Shinkansen",
            amount: 100,
            currency: "CNY",
            category: .transport,
            date: now.addingTimeInterval(86_400),
            paidByMemberID: bob.id,
            participantMemberIDs: [alice.id, bob.id],
            customShares: [alice.id: 30, bob.id: 70],
            splitMode: .custom
        )
        let book = TravelLedgerBook(
            name: "Tokyo Ledger",
            defaultCurrency: "CNY",
            budget: 2000,
            members: [alice, bob, charlie],
            entries: [dinner, train]
        )
        let fxCache = ["JPY_CNY": 0.05]
        let bookTotalCNY = book.total(in: "CNY", cachedPairs: fxCache)
        precondition(abs(bookTotalCNY - 550) < 0.01) // 9000 * 0.05 + 100
        let catTotals = book.categoryTotals(in: "CNY", cachedPairs: fxCache)
        precondition(catTotals.first?.category == .dining && abs((catTotals.first?.amount ?? 0) - 450) < 0.01)
        let balances = book.memberBalances(in: "CNY", cachedPairs: fxCache)
        let aliceBal = balances.first { $0.id == alice.id }!
        let bobBal = balances.first { $0.id == bob.id }!
        let charlieBal = balances.first { $0.id == charlie.id }!
        // Equal split of 450 -> 150 each; Custom split of 100 -> Alice 30, Bob 70
        // Alice paid 450, owed 180 -> net +270
        // Bob paid 100, owed 220 -> net -120
        // Charlie paid 0, owed 150 -> net -150
        precondition(abs(aliceBal.net - 270) < 0.01)
        precondition(abs(bobBal.net + 120) < 0.01)
        precondition(abs(charlieBal.net + 150) < 0.01)
        let transfers = book.settlements(in: "CNY", cachedPairs: fxCache)
        precondition(transfers.count == 2)
        precondition(abs(transfers.reduce(0) { $0 + $1.amount } - 270) < 0.01)

        let encodedBook = try JSONEncoder().encode(book)
        let decodedBook = try JSONDecoder().decode(TravelLedgerBook.self, from: encodedBook)
        precondition(decodedBook.entries.count == 2 && decodedBook.members.count == 3)

        try checkAI()
        print("Vouser model checks passed")
    }

    private static func checkAI() throws {
        let plan = """
        A short visit
        ```json
        {"title":"Kyoto","destination":"Japan","zone":"Asia/Tokyo","start":"2027-04-01","end":"2027-04-02",
         "stops":[{"title":"Walk","date":"2027-04-02","kind":"sight","address":"Higashiyama","notes":"private note"},
                  {"title":"Train","date":"2027-04-01","time":"09:15","kind":"transit","mode":"rail","place":"Osaka","destination":"Kyoto"}]}
        ```
        """
        let jeju = """
        济州岛六日游
        {"title":"济州岛","destination":"济州岛","zone":"Asia/Seoul","start":"2027-03-08","end":"2027-03-13",
        "stops":[{"title":"到达","date":"2027-03-08","kind":"custom"},{"title":"返程","date":"2027-03-13","kind":"custom"}]}
        """
        let jejuData = try JSONSerialization.data(withJSONObject: ["text": jeju, "sources": [String](), "charged": true, "search_fallback": true] as [String: Any])
        var jejuReply = try AIMemberProxy.decodeReply(jejuData)
        let question = "我要去韩国济州岛玩，2027年3月8号到3月13号，帮我制作一个计划"
        precondition(AIMessage.planning(question))
        jejuReply.prepare(question: question, document: false, itinerary: false, search: true)
        precondition(jejuReply.searchFallback == true && jejuReply.summary?.contains(L("未联网核验", "Not verified online")) == true)
        precondition(jejuReply.trip?.zoneID == "Asia/Seoul" && jejuReply.trip?.stops.count == 2)
        let (summary, draft) = try AIPlan.parse(plan)
        guard let trip = draft else { preconditionFailure("Missing trip") }
        var response = AIMessage(user: false, text: summary, trip: trip)
        response.prepare(question: "Plan a trip", document: false, itinerary: false, search: false)
        let thread = AIConversation(messages: [AIMessage(user: true, text: "Kyoto"), response])
        let restored = try JSONDecoder().decode(AIConversation.self, from: JSONEncoder().encode(thread))
        precondition(restored.id == thread.id && restored.messages.last?.trip?.id == trip.id)
        precondition(restored.messages.last?.id == response.id && restored.title == "Kyoto")
        precondition(restored.transcript(name: "Derek").contains("Vouser"))
        precondition(AIMessage.planning("想去杭州玩几天") && !AIMessage.planning("不要创建旅行卡片"))
        var planning = AIMessage(user: false, text: "Which dates?")
        planning.prepare(question: "帮我安排杭州三天两晚", document: false, itinerary: false, search: false)
        precondition(planning.offer && planning.trip == nil)
        var declined = AIMessage(user: false, charged: false, text: "Out of scope")
        declined.prepare(question: "Plan a trip", document: false, itinerary: false, search: true)
        precondition(!declined.offer && declined.suggestions.count == 2)
        var weather = AIMessage(user: false, text: "Sunny")
        weather.prepare(question: "Weather?", document: false, itinerary: false, search: true)
        precondition(!weather.offer && (1...3).contains(weather.suggestions.count))
        precondition(summary == "A short visit" && trip.days.count == 2 && trip.stops.count == 2)
        precondition(trip.stops[0].journey?.destination.name == "Kyoto")
        precondition(trip.stops[0].start == trip.start.at(hour: 9, minute: 15, in: trip.zone))
        precondition(trip.stops[1].address == "Higashiyama" && trip.stops[1].start == nil)
        precondition(!AIPlan.context(trip).contains("private note"))
        for (key, replacement) in [("09:15", "25:01"), ("Asia/Tokyo", "Missing/Zone"),
                                   ("2027-04-02", "2027-02-30"), ("2027-04-02", "2029-04-02"),
                                   ("2027-04-01", "2027-04-03")] {
            let invalid = plan.replacingOccurrences(of: key, with: replacement)
            precondition((try? AIPlan.parse(invalid)) == nil)
        }
        var provider = AIProvider(base: "https://example.org/v1", model: "test", key: "test")
        precondition(provider.endpoint?.path == "/v1/chat/completions")
        let chat = try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": plan]]]])
        let result = try provider.decode(chat, search: false)
        precondition(result.trip?.stops.count == 2)
        provider.api = .responses
        precondition(provider.endpoint?.path == "/v1/responses")
        let message: [String: Any] = ["type": "message", "content": [["text": "Answer",
            "annotations": [["url": "https://example.org/info"], ["url": "file:///blocked"]]]]]
        let missing = try JSONSerialization.data(withJSONObject: ["output": [message]])
        precondition((try? provider.decode(missing, search: true)) == nil)
        let call = ["type": "web_search_call", "status": "completed"]
        let data = try JSONSerialization.data(withJSONObject: ["output": [call, message]])
        let answer = try provider.decode(data, search: true)
        precondition(answer.text == "Answer" && answer.sources.count == 1 && answer.trip == nil)
        provider.base = "http://example.org"
        precondition(!provider.ready)
    }
}

