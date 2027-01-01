import Foundation

struct AIProblem: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

// Only import itinerary data. Model output cannot set IDs, notifications or account state.
struct AIPlan: Decodable {
    struct Item: Decodable {
        let title: String
        let date: String
        let time: String?
        let kind: StopKind
        let place: String?
        let localPlace: String?
        let address: String?
        let notes: String?
        let zone: String?
        let mode: TravelMode?
        let destination: String?
        let localDestination: String?
        let destinationAddress: String?
        let service: String?
    }

    let title: String
    let destination: String
    let localDestination: String?
    let start: String
    let end: String
    let zone: String
    let stops: [Item]

    static let instructions = """
    For a request to plan, create or convert a trip, ask for missing travel dates or destination first.
    Once known, give a short summary and append exactly one fenced json block, no comments:
    ```json
    {"title":"Kyoto","destination":"Kyoto","localDestination":"京都市","start":"2027-04-02","end":"2027-04-04","zone":"Asia/Tokyo","stops":[{"date":"2027-04-02","time":"09:00","kind":"sight","title":"Visit temple","place":"Kiyomizu-dera","localPlace":"清水寺","address":"1-294 Kiyomizu, Higashiyama Ward, Kyoto","notes":"..."}]}
    ```
    Use actual requested dates, ISO yyyy-MM-dd, local HH:mm or null, IANA zone (override per stop with zone if needed).
    CRITICAL FOR MAP GEOCODING:
    - Every sight, dining, hotel, event, transit and flight stop MUST name a REAL, SPECIFIC, well-known searchable venue, landmark, market, beach, restaurant, cafe or hotel.
    - NEVER use generic placeholders like "当地餐馆", "济州市区", "海边散步", "附近餐厅", "local restaurant", or "downtown area" as place! Pick a concrete famous/well-rated venue and remind the user in notes to verify hours/availability.
    - Put the clean display name (in the user's language, NO mixed bilingual suffix) in "place".
    - Put the official local-language name (e.g. Hangul in South Korea like "협재해수욕장", "성산일출봉", "동문재래시장", "숙성도"; Japanese in Japan like "清水寺"; official English elsewhere) directly in "localDestination" and "localPlace". NEVER put map search names only in "notes".
    - Fill "address" with the real street/road or district+city address (verify via web search when available; never leave address empty when the city/district is known).
    kind: sight, dining, hotel, event, custom, transit or flight. For transit/flight place is origin,
    include destination, optional localDestination, destinationAddress and service, and mode: driving, rail, flight, coach, ferry or walking.
    Never invent confirmed reservations or ticket numbers. Keep uncertain opening hours/prices in notes.
    For changes return the full revised plan. Do not output JSON for normal questions or advice.
    """

    static var invalid: AIProblem {
        AIProblem(L("计划中的日期、时区或行程信息不完整，请让 AI 修正后再创建。", "Check the dates, time zones and stops with AI before creating this trip."))
    }

    static func parse(_ reply: String) throws -> (String, Trip?) {
        let raw = reply.trimmed
        guard let start = raw.firstIndex(of: "{"),
              raw.hasPrefix("{") || raw.contains("```json") || raw.contains("\"stops\"") else {
            return (reply, nil)
        }
        guard let end = raw.lastIndex(of: "}"), start < end,
              let plan = try? JSONDecoder().decode(Self.self, from: Data(raw[start...end].utf8)) else {
            throw invalid
        }
        let summary = String(raw[..<start]).replacingOccurrences(of: "```json", with: "").replacingOccurrences(of: "```", with: "").trimmed
        return (summary, try plan.makeTrip())
    }

    private func makeTrip() throws -> Trip {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = TravelDay.calendar(.gmt)
        format.timeZone = .gmt
        format.dateFormat = "yyyy-MM-dd"
        format.isLenient = false
        func day(_ value: String) throws -> TravelDay {
            guard value.count == 10, let date = format.date(from: value), format.string(from: date) == value,
                  (1900...2200).contains(format.calendar.component(.year, from: date)) else { throw Self.invalid }
            return TravelDay(date, in: .gmt)
        }
        let first = try day(start), last = try day(end)
        guard !title.trimmed.isEmpty, !destination.trimmed.isEmpty, TimeZone(identifier: zone) != nil,
              first <= last, last < first.adding(366), !stops.isEmpty else { throw Self.invalid }
        var trip = Trip(title: title.trimmed, destination: destination.trimmed, start: first, end: last, zoneID: zone)
        let cleanLocalDestination = localDestination?.trimmed
        trip.overview = TripOverview(
            destination: TravelPlace(
                name: trip.destination,
                zoneID: zone,
                searchName: cleanLocalDestination?.isEmpty == false ? cleanLocalDestination : nil
            ),
            originZoneID: zone
        )
        for item in stops {
            let date = try day(item.date)
            guard date >= first, date <= last, !item.title.trimmed.isEmpty,
                  let local = TimeZone(identifier: item.zone ?? zone) else { throw Self.invalid }
            var stop = Stop(day: date, zoneID: local.identifier)
            stop.title = item.title.trimmed
            stop.kind = item.kind
            stop.notes = item.notes?.trimmed ?? ""
            stop.place = item.place?.trimmed ?? ""
            stop.address = item.address?.trimmed ?? ""
            let cleanLocalPlace = item.localPlace?.trimmed
            if let cleanLocalPlace, !cleanLocalPlace.isEmpty {
                stop.mappedPlace = TravelPlace(
                    name: stop.place,
                    address: stop.address,
                    zoneID: stop.zoneID,
                    searchName: cleanLocalPlace
                )
            }
            if let time = item.time, !time.isEmpty {
                guard time.count == 5, time.filter({ $0.isNumber }).count == 4, time.dropFirst(2).first == ":",
                      let hour = Int(time.prefix(2)), let minute = Int(time.suffix(2)),
                      (0..<24).contains(hour), (0..<60).contains(minute) else { throw Self.invalid }
                let parts = DateComponents(year: date.year, month: date.month, day: date.day, hour: hour, minute: minute)
                let calendar = TravelDay.calendar(local)
                guard let instant = calendar.date(from: parts),
                      TravelDay(instant, in: local) == date,
                      calendar.component(.hour, from: instant) == hour,
                      calendar.component(.minute, from: instant) == minute else { throw Self.invalid }
                stop.start = instant
            }
            if item.kind == .flight || item.kind == .transit {
                guard let target = item.destination?.trimmed, !target.isEmpty, !stop.navigablePlace.label.isEmpty,
                      let mode = item.kind == .flight ? TravelMode.flight : item.mode else { throw Self.invalid }
                let cleanLocalTarget = item.localDestination?.trimmed
                stop.journey = JourneySegment(
                    mode: mode,
                    origin: stop.navigablePlace,
                    destination: TravelPlace(
                        name: target,
                        address: item.destinationAddress?.trimmed ?? "",
                        searchName: cleanLocalTarget?.isEmpty == false ? cleanLocalTarget : nil
                    ),
                    service: item.service ?? ""
                )
            }
            trip.stops.append(stop)
        }
        trip.stops.sort {
            if $0.day != $1.day { return $0.day < $1.day }
            return ($0.start ?? .distantFuture) < ($1.start ?? .distantFuture)
        }
        return trip
    }

    static func context(_ trip: Trip) -> String {
        let lines = trip.stops.map { stop in
            [stop.day.display("yyyy-MM-dd"), stop.timeLabel, stop.zoneID, stop.title,
             stop.routeText ?? stop.navigablePlace.label].joined(separator: " · ")
        }
        return ([trip.title, trip.destination, trip.start.display("yyyy-MM-dd") + " – " + trip.end.display("yyyy-MM-dd")] + lines).joined(separator: "\n")
    }
}
