import Observation
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import UserNotifications

// MARK: - Models

struct CompanionUser: Codable, Identifiable, Equatable, Hashable {
    let uid: String
    var username: String
    var bio: String
    var online: Bool
    var lastSeen: Int

    var id: String { uid }

    enum CodingKeys: String, CodingKey {
        case uid, username, bio, online
        case lastSeen = "last_seen"
    }

    var presenceText: String {
        if online { return L("在线", "Online") }
        guard lastSeen > 0 else { return L("离线", "Offline") }
        let delta = max(0, Int(Date().timeIntervalSince1970) - lastSeen)
        if delta < 3600 {
            let mins = max(1, delta / 60)
            return L("\(mins) 分钟前活跃", "Active \(mins)m ago")
        }
        if delta < 86400 {
            let hrs = delta / 3600
            return L("\(hrs) 小时前活跃", "Active \(hrs)h ago")
        }
        let days = delta / 86400
        return L("\(days) 天前活跃", "Active \(days)d ago")
    }
}

struct CompanionRequest: Codable, Identifiable, Equatable {
    let id: String
    let user: CompanionUser
    let createdAt: Int

    enum CodingKeys: String, CodingKey {
        case id, user
        case createdAt = "created_at"
    }
}

struct CompanionLookupResult: Codable, Equatable {
    let uid: String
    let username: String
    let bio: String
    let online: Bool
    let lastSeen: Int
    let relation: String

    enum CodingKeys: String, CodingKey {
        case uid, username, bio, online, relation
        case lastSeen = "last_seen"
    }
}

struct CompanionFileMeta: Codable, Equatable {
    let fileID: String
    let fileName: String
    let fileMime: String
    let fileSize: Int
    var savedAt: Int?
    var expiresAt: Int
    var deleted: Bool?

    enum CodingKeys: String, CodingKey {
        case fileID = "file_id"
        case fileName = "file_name"
        case fileMime = "file_mime"
        case fileSize = "file_size"
        case savedAt = "saved_at"
        case expiresAt = "expires_at"
        case deleted
    }

    func retentionLabel(now: Date = .now) -> String {
        let nowSec = Int(now.timeIntervalSince1970)
        if deleted == true || expiresAt <= nowSec {
            return L("服务器已清理", "Expired on server")
        }
        let remain = expiresAt - nowSec
        if remain < 3600 {
            let mins = max(1, remain / 60)
            return L("服务器剩 \(mins) 分钟", "\(mins)m left on server")
        }
        let hrs = max(1, remain / 3600)
        return L("服务器剩 \(hrs) 小时", "\(hrs)h left on server")
    }
}

struct CompanionTripCardPayload: Codable, Equatable {
    let shareID: String
    let tripID: String
    let title: String
    let destination: String
    let dateRange: String
    let ownerUID: String
    let ownerUsername: String

    enum CodingKeys: String, CodingKey {
        case shareID = "share_id"
        case tripID = "trip_id"
        case title, destination
        case dateRange = "date_range"
        case ownerUID = "owner_uid"
        case ownerUsername = "owner_username"
    }
}

struct CompanionMessage: Codable, Identifiable, Equatable {
    enum Kind: String, Codable {
        case text, image, file
        case tripCard = "trip_card"
    }

    let id: String
    let fromUID: String
    let toUID: String
    let kind: Kind
    var text: String
    var file: CompanionFileMeta?
    var createdAt: Int
    var readAt: Int?
    var localFileName: String?
    var savedLocally: Bool = false

    @MainActor var isOutgoing: Bool {
        fromUID == VouserAccountStore.shared.uid
    }

    var date: Date {
        Date(timeIntervalSince1970: TimeInterval(createdAt))
    }
}

private struct CompanionLocalArchive: Codable {
    var friends: [CompanionUser] = []
    var conversations: [String: [CompanionMessage]] = [:]
    var unreadCounts: [String: Int] = [:]
    var knownIncomingRequestIDs: [String] = []
    var knownFriendUIDs: [String] = []
}

// MARK: - Store (Local-first storage + server ephemeral relay)

@MainActor
@Observable
final class CompanionStore {
    static let shared = CompanionStore()

    var friends: [CompanionUser] = []
    var incomingRequests: [CompanionRequest] = []
    var outgoingRequests: [CompanionRequest] = []
    var conversations: [String: [CompanionMessage]] = [:]
    var unreadCounts: [String: Int] = [:]
    var activePeerUID: String?
    var lastError: String?
    var syncRevision: Int = 0

    @ObservationIgnored private var loadedUID = ""
    @ObservationIgnored private var hasSyncedOnce = false
    @ObservationIgnored private var knownIncomingIDs: Set<String> = []
    @ObservationIgnored private var knownFriendUIDs: Set<String> = []
    @ObservationIgnored private var knownPendingCollabKeys: Set<String> = []
    @ObservationIgnored private var pollingTask: Task<Void, Never>?
    @ObservationIgnored private weak var attachedTripStore: TripStore?

    var appliedShareIDs: Set<String> = []

    func tripForSharedID(_ shareID: String) -> Trip? {
        attachedTripStore?.trips.first { $0.collaboration?.shareID == shareID && $0.collaboration?.isActive == true }
    }

    func attachTripStore(_ store: TripStore) {
        attachedTripStore = store
    }

    static let supportedTypes: [UTType] = {
        var list: [UTType] = [
            .pdf, .image, .jpeg, .png, .heic, .webP,
            .plainText, .utf8PlainText, .text, .rtf,
            .json, .commaSeparatedText, .html, .xml
        ]
        if let md = UTType(filenameExtension: "md") { list.append(md) }
        return list
    }()

    var totalBadgeCount: Int {
        unreadCounts.values.reduce(0, +) + incomingRequests.count
    }

    private var currentUID: String {
        VouserAccountStore.shared.uid.trimmed
    }

    private func baseFolder(for uid: String) -> URL {
        let dir = URL.applicationSupportDirectory
            .appending(path: "VouserCompanions", directoryHint: .isDirectory)
            .appending(path: uid, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func archiveURL(for uid: String) -> URL {
        baseFolder(for: uid).appending(path: "history.json")
    }

    private func filesFolder(for uid: String) -> URL {
        let dir = baseFolder(for: uid).appending(path: "Files", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func localFileURL(for message: CompanionMessage) -> URL? {
        guard !currentUID.isEmpty, let localName = message.localFileName, !localName.isEmpty else { return nil }
        let url = filesFolder(for: currentUID).appending(path: localName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func loadIfNeeded() {
        let uid = currentUID
        guard !uid.isEmpty else {
            loadedUID = ""
            friends = []
            incomingRequests = []
            outgoingRequests = []
            conversations = [:]
            unreadCounts = [:]
            knownIncomingIDs = []
            knownFriendUIDs = []
            return
        }
        guard loadedUID != uid else { return }
        loadedUID = uid
        hasSyncedOnce = false
        knownPendingCollabKeys = []
        appliedShareIDs = []
        let url = archiveURL(for: uid)
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(CompanionLocalArchive.self, from: data) {
            friends = decoded.friends
            conversations = decoded.conversations
            unreadCounts = decoded.unreadCounts
            knownIncomingIDs = Set(decoded.knownIncomingRequestIDs)
            knownFriendUIDs = Set(decoded.knownFriendUIDs)
        } else {
            friends = []
            conversations = [:]
            unreadCounts = [:]
            knownIncomingIDs = []
            knownFriendUIDs = []
        }
    }

    private func persist() {
        let uid = currentUID
        guard !uid.isEmpty, loadedUID == uid else { return }
        let snapshot = CompanionLocalArchive(
            friends: friends,
            conversations: conversations,
            unreadCounts: unreadCounts,
            knownIncomingRequestIDs: Array(knownIncomingIDs),
            knownFriendUIDs: Array(knownFriendUIDs)
        )
        if let data = try? JSONEncoder().encode(snapshot) {
            try? data.write(to: archiveURL(for: uid), options: [.atomic, .completeFileProtection])
        }
    }

    func startPolling(intervalSeconds: Double = 6.0) {
        stopPolling()
        pollingTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                if VouserAccountStore.shared.isAuthenticated {
                    await self.sync()
                }
                let sleepTime = self.activePeerUID != nil ? 2.5 : intervalSeconds
                try? await Task.sleep(for: .seconds(sleepTime))
            }
        }
    }

    func stopPolling() {
        pollingTask?.cancel()
        pollingTask = nil
    }

    // MARK: API Helper

    private func apiRequest(path: String, method: String = "GET", body: [String: Any]? = nil,
                            queryItems: [URLQueryItem] = [], timeout: TimeInterval = 30) async throws -> Data {
        let token = VouserAccountStore.shared.sessionToken
        guard !token.isEmpty else {
            throw AIProblem(L("请先登录 Vouser 账号。", "Please sign in first."))
        }
        var comps = URLComponents(url: VouserServerConfig.baseURL.appending(path: path), resolvingAgainstBaseURL: false)
        if !queryItems.isEmpty { comps?.queryItems = queryItems }
        guard let url = comps?.url else {
            throw AIProblem(L("服务器地址无效。", "Invalid server URL."))
        }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = method
        req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        req.setValue(String(VouserServerConfig.currentBuild), forHTTPHeaderField: "X-Vouser-Build")
        req.setValue(VouserServerConfig.currentVersion, forHTTPHeaderField: "X-Vouser-Version")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            let msg = (json?["message"] as? String)?.trimmed
            throw AIProblem((msg?.isEmpty == false ? msg! : L("请求失败（HTTP \(code)）。", "Request failed (HTTP \(code)).")))
        }
        return data
    }

    // MARK: Sync & Notifications

    func sync() async {
        loadIfNeeded()
        guard VouserAccountStore.shared.isAuthenticated else { return }
        var trackedFileIDs: [String] = []
        for msgs in conversations.values {
            for m in msgs {
                if let fid = m.file?.fileID, m.file?.deleted != true {
                    trackedFileIDs.append(fid)
                }
            }
        }
        let query = trackedFileIDs.isEmpty
            ? []
            : [URLQueryItem(name: "file_ids", value: Array(Set(trackedFileIDs).prefix(80)).joined(separator: ","))]
        do {
            let data = try await apiRequest(path: "api/v1/companions/sync", queryItems: query)
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
            let decoder = JSONDecoder()

            let newFriends = (try? decoder.decode([CompanionUser].self, from: JSONSerialization.data(withJSONObject: json["friends"] ?? []))) ?? friends
            let newIncoming = (try? decoder.decode([CompanionRequest].self, from: JSONSerialization.data(withJSONObject: json["incoming_requests"] ?? []))) ?? []
            let newOutgoing = (try? decoder.decode([CompanionRequest].self, from: JSONSerialization.data(withJSONObject: json["outgoing_requests"] ?? []))) ?? []

            // Notify on newly arrived friend requests
            let shouldNotify = hasSyncedOnce
            for req in newIncoming where !knownIncomingIDs.contains(req.id) {
                knownIncomingIDs.insert(req.id)
                if shouldNotify {
                    pushLocalNotification(
                        id: "companion.req.\(req.id)",
                        title: L("新的好友申请", "New Friend Request"),
                        body: L("\(req.user.username)（UID \(req.user.uid)）请求添加你为旅行伙伴。",
                                "\(req.user.username) (UID \(req.user.uid)) wants to connect.")
                    )
                }
            }
            // Notify on newly accepted friends
            for f in newFriends where !knownFriendUIDs.contains(f.uid) {
                knownFriendUIDs.insert(f.uid)
                if shouldNotify {
                    pushLocalNotification(
                        id: "companion.acc.\(f.uid)",
                        title: L("好友已添加", "Friend Added"),
                        body: L("你和 \(f.username) 已成为旅行伙伴，现在可以开始聊天了。",
                                "You and \(f.username) are now connected.")
                    )
                }
            }
            hasSyncedOnce = true
            friends = newFriends
            incomingRequests = newIncoming
            outgoingRequests = newOutgoing

            // Process incoming messages
            if let rawMsgs = json["messages"] as? [[String: Any]] {
                var readNowIDs: [String] = []
                for item in rawMsgs {
                    guard let id = item["id"] as? String,
                          let fromUID = item["from_uid"] as? String,
                          let toUID = item["to_uid"] as? String,
                          let kindRaw = item["kind"] as? String,
                          let kind = CompanionMessage.Kind(rawValue: kindRaw),
                          let createdAt = item["created_at"] as? Int else { continue }
                    let text = item["text"] as? String ?? ""
                    var fileMeta: CompanionFileMeta?
                    if let fileDict = item["file"] as? [String: Any],
                       let fileData = try? JSONSerialization.data(withJSONObject: fileDict) {
                        fileMeta = try? decoder.decode(CompanionFileMeta.self, from: fileData)
                    }
                    let msg = CompanionMessage(id: id, fromUID: fromUID, toUID: toUID, kind: kind,
                                               text: text, file: fileMeta, createdAt: createdAt)
                    var list = conversations[fromUID] ?? []
                    if !list.contains(where: { $0.id == msg.id }) {
                        list.append(msg)
                        conversations[fromUID] = list
                        let senderName = friends.first(where: { $0.uid == fromUID })?.username ?? "UID \(fromUID)"
                        if activePeerUID == fromUID {
                            readNowIDs.append(msg.id)
                        } else {
                            unreadCounts[fromUID, default: 0] += 1
                            let preview: String = {
                                switch kind {
                                case .text: return text
                                case .image: return L("[图片]", "[Image]")
                                case .file: return L("[文件] \(fileMeta?.fileName ?? "")", "[File] \(fileMeta?.fileName ?? "")")
                                case .tripCard:
                                    let card = text.data(using: .utf8).flatMap { try? JSONDecoder().decode(CompanionTripCardPayload.self, from: $0) }
                                    let label = card?.title.trimmed.isEmpty == false ? card!.title : (card?.destination ?? "")
                                    return L("[旅行卡片] \(label)", "[Trip Card] \(label)")
                                }
                            }()
                            pushLocalNotification(id: "companion.msg.\(msg.id)", title: senderName, body: preview)
                        }
                    }
                }
                if let activePeerUID, !readNowIDs.isEmpty {
                    Task { await markRead(peerUID: activePeerUID, messageIDs: readNowIDs) }
                }
            }

            // Process read receipts
            if let rawRcpts = json["receipts"] as? [[String: Any]] {
                for r in rawRcpts {
                    guard let fromUID = r["from_uid"] as? String,
                          let msgID = r["message_id"] as? String,
                          let readAt = r["read_at"] as? Int else { continue }
                    if var list = conversations[fromUID],
                       let idx = list.firstIndex(where: { $0.id == msgID }) {
                        list[idx].readAt = readAt
                        conversations[fromUID] = list
                    }
                }
            }

            // Update file retention statuses
            if let statuses = json["file_statuses"] as? [String: [String: Any]] {
                for (peer, var list) in conversations {
                    var changed = false
                    for i in list.indices {
                        if let fid = list[i].file?.fileID,
                           let dict = statuses[fid],
                           let fdata = try? JSONSerialization.data(withJSONObject: dict),
                           let updatedMeta = try? decoder.decode(CompanionFileMeta.self, from: fdata) {
                            list[i].file = updatedMeta
                            changed = true
                        }
                    }
                    if changed { conversations[peer] = list }
                }
            }

            // Process shared trips & revocations
            if let rawShared = json["shared_trips"] as? [[String: Any]] {
                applySharedTripsPayload(rawShared)
            }
            if let rawRevoked = json["revoked_trips"] as? [[String: Any]] {
                applyRevokedTripsPayload(rawRevoked)
            }

            lastError = nil
            syncRevision += 1
            persist()
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: Trip Sharing & Collaboration Sync

    private func parseCollaborationMeta(from dict: [String: Any]) -> TripCollaborationMeta? {
        guard let shareID = dict["share_id"] as? String,
              let ownerUID = dict["owner_uid"] as? String,
              let ownerName = dict["owner_username"] as? String,
              let roleRaw = dict["viewer_role"] as? String else { return nil }
        let role: TripCollaborationMeta.Role = roleRaw == "owner" ? .owner : (roleRaw == "edit" ? .edit : .view)
        let active = (dict["active"] as? Bool) ?? true
        let version = (dict["version"] as? Int) ?? 1
        var collabs: [TripCollaborationMeta.Collaborator] = []
        if let rawCollabs = dict["collaborators"] as? [[String: Any]],
           let data = try? JSONSerialization.data(withJSONObject: rawCollabs),
           let decoded = try? JSONDecoder().decode([TripCollaborationMeta.Collaborator].self, from: data) {
            collabs = decoded
        }
        return TripCollaborationMeta(
            shareID: shareID,
            ownerUID: ownerUID,
            ownerUsername: ownerName,
            role: role,
            isActive: active,
            collaborators: collabs,
            version: version
        )
    }

    private func applySharedTripsPayload(_ items: [[String: Any]]) {
        guard let tripStore = attachedTripStore else { return }
        let decoder = JSONDecoder()
        for dict in items {
            guard let meta = parseCollaborationMeta(from: dict),
                  let tripIDStr = dict["trip_id"] as? String,
                  let tripID = UUID(uuidString: tripIDStr) else { continue }

            // Notify owner on new pending collaboration requests
            if meta.role == .owner {
                for person in meta.pendingCollaborators {
                    let key = "\(meta.shareID):\(person.uid)"
                    if knownPendingCollabKeys.insert(key).inserted && hasSyncedOnce {
                        let tripTitle = (dict["title"] as? String)?.trimmed ?? ""
                        pushLocalNotification(
                            id: "companion.collab.req.\(key)",
                            title: L("新的旅行协作申请", "Collaboration Request"),
                            body: L("\(person.username) 申请协作「\(tripTitle)」。",
                                    "\(person.username) requested to collaborate on \"\(tripTitle)\".")
                        )
                    }
                }
            } else {
                appliedShareIDs.remove(meta.shareID)
            }

            let existingTrip = tripStore.trip(tripID)
            let localVersion = existingTrip?.collaboration?.version ?? 0
            let localBook = TravelLedgerStore.shared.book(linkedTo: tripID)
            let shouldSyncLedger = meta.version > localVersion || (localBook == nil && meta.role != .owner)

            // Sync bound ledger snapshot FIRST (only when newer or missing), then ensure collaborator members exist
            if shouldSyncLedger {
                if let ledgerJSON = dict["ledger_json"] as? String, !ledgerJSON.trimmed.isEmpty,
                   let ledgerData = ledgerJSON.data(using: .utf8),
                   let syncedBook = try? decoder.decode(TravelLedgerBook.self, from: ledgerData) {
                    TravelLedgerStore.shared.applySyncedBook(syncedBook)
                } else if meta.version > localVersion && meta.role != .owner {
                    let isCleared = (dict["ledger_json"] == nil) || (dict["ledger_json"] is NSNull) || ((dict["ledger_json"] as? String)?.trimmed.isEmpty == true)
                    if isCleared && localBook != nil {
                        TravelLedgerStore.shared.removeLinkedBook(for: tripID)
                    }
                }
            }
            TravelLedgerStore.shared.ensureCollaborators(meta.activeCollaborators, in: tripID)

            if let existing = existingTrip {
                if meta.version > localVersion || existing.collaboration != meta {
                    if meta.role != .owner,
                       meta.version > localVersion,
                       let tripJSON = dict["trip_json"] as? String,
                       let tripData = tripJSON.data(using: .utf8),
                       var remoteTrip = try? decoder.decode(Trip.self, from: tripData) {
                        remoteTrip.collaboration = meta
                        tripStore.save(remoteTrip, fromRemoteSync: true)
                    } else {
                        var updated = existing
                        updated.collaboration = meta
                        tripStore.save(updated, fromRemoteSync: true)
                    }
                }
            } else if meta.role != .owner,
                      let tripJSON = dict["trip_json"] as? String,
                      let tripData = tripJSON.data(using: .utf8),
                      var remoteTrip = try? decoder.decode(Trip.self, from: tripData) {
                remoteTrip.collaboration = meta
                tripStore.save(remoteTrip, fromRemoteSync: true)
                pushLocalNotification(
                    id: "companion.trip.join.\(meta.shareID)",
                    title: L("已加入协作旅行", "Joined Shared Trip"),
                    body: L("你已加入「\(remoteTrip.title)」（\(meta.role.label)）。",
                            "You joined \"\(remoteTrip.title)\" (\(meta.role.label)).")
                )
            }
        }
    }

    private func applyRevokedTripsPayload(_ items: [[String: Any]]) {
        guard let tripStore = attachedTripStore else { return }
        for dict in items {
            guard let tripIDStr = dict["trip_id"] as? String,
                  let tripID = UUID(uuidString: tripIDStr) else { continue }
            let reason = (dict["reason"] as? String) ?? "revoked"
            if let existing = tripStore.trip(tripID), existing.collaboration?.role != .owner {
                tripStore.delete(tripID, fromRemoteSync: true)
                TravelLedgerStore.shared.removeLinkedBook(for: tripID)
                let text: String = {
                    switch reason {
                    case "deleted": L("创建者已删除该旅行，本地协作数据已清理。", "The creator deleted this trip. Local copy removed.")
                    case "archived": L("创建者已归档该旅行，本地协作权限已关闭。", "The creator archived this trip. Access closed.")
                    default: L("该旅行的共享协作已结束，本地数据已移除。", "Trip sharing ended. Local copy removed.")
                    }
                }()
                pushLocalNotification(
                    id: "companion.trip.revoked.\(tripID.uuidString)",
                    title: existing.title.trimmed.isEmpty ? L("协作已结束", "Sharing Ended") : existing.title,
                    body: text
                )
            }
        }
    }

    func shareTrip(_ trip: Trip, to recipientUIDs: [String]) async throws -> TripCollaborationMeta {
        let encoder = JSONEncoder()
        let tripJSON = String(data: try encoder.encode(trip), encoding: .utf8) ?? "{}"
        let ledgerJSON: String? = TravelLedgerStore.shared.book(linkedTo: trip.id).flatMap {
            (try? encoder.encode($0)).flatMap { String(data: $0, encoding: .utf8) }
        }
        var body: [String: Any] = [
            "trip_id": trip.id.uuidString,
            "title": trip.title,
            "destination": trip.destination,
            "date_range": trip.dateRange,
            "trip_json": tripJSON,
            "recipient_uids": recipientUIDs
        ]
        if let ledgerJSON { body["ledger_json"] = ledgerJSON }
        let data = try await apiRequest(path: "api/v1/companions/trip/share", method: "POST", body: body, timeout: 60)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let shareDict = json["share"] as? [String: Any],
              let meta = parseCollaborationMeta(from: shareDict) else {
            throw AIProblem(L("分享旅行卡片失败。", "Failed to share trip card."))
        }
        var updated = trip
        updated.collaboration = meta
        attachedTripStore?.save(updated, fromRemoteSync: true)
        TravelLedgerStore.shared.ensureCollaborators(meta.activeCollaborators, in: trip.id)

        // Immediately record the outgoing trip_card bubble in the sender's local chat history!
        let sentTo = (json["sent_to"] as? [String]) ?? recipientUIDs
        let payload = CompanionTripCardPayload(
            shareID: meta.shareID,
            tripID: trip.id.uuidString,
            title: trip.title,
            destination: trip.destination,
            dateRange: trip.dateRange,
            ownerUID: meta.ownerUID,
            ownerUsername: meta.ownerUsername
        )
        if let payloadData = try? encoder.encode(payload),
           let payloadText = String(data: payloadData, encoding: .utf8) {
            let nowSec = Int(Date().timeIntervalSince1970)
            for peerUID in sentTo where peerUID != currentUID {
                let cardMsg = CompanionMessage(
                    id: UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: ""),
                    fromUID: currentUID,
                    toUID: peerUID,
                    kind: .tripCard,
                    text: payloadText,
                    createdAt: nowSec
                )
                var list = conversations[peerUID] ?? []
                list.append(cardMsg)
                conversations[peerUID] = list
            }
            syncRevision += 1
            persist()
        }
        return meta
    }

    func applyCollaboration(shareID: String) async throws -> String {
        let data = try await apiRequest(path: "api/v1/companions/trip/apply", method: "POST", body: ["share_id": shareID])
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let role = json?["role"] as? String ?? "pending"
        if role == "pending" {
            appliedShareIDs.insert(shareID)
        }
        await sync()
        return role
    }

    func manageCollaboration(shareID: String, action: String, targetUID: String? = nil) async throws -> TripCollaborationMeta? {
        var body: [String: Any] = ["share_id": shareID, "action": action]
        if let targetUID { body["target_uid"] = targetUID }
        let data = try await apiRequest(path: "api/v1/companions/trip/manage", method: "POST", body: body)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let shareDict = json["share"] as? [String: Any] else { return nil }
        let meta = parseCollaborationMeta(from: shareDict)
        if let tripIDStr = shareDict["trip_id"] as? String,
           let tripID = UUID(uuidString: tripIDStr),
           let existing = attachedTripStore?.trip(tripID) {
            var updated = existing
            updated.collaboration = action == "close" ? nil : meta
            attachedTripStore?.save(updated, fromRemoteSync: true)
            if let meta, meta.isActive {
                TravelLedgerStore.shared.ensureCollaborators(meta.activeCollaborators, in: tripID)
            }
        }
        await sync()
        return meta
    }

    func syncTripIfShared(_ trip: Trip, clearLedger: Bool = false) {
        guard VouserAccountStore.shared.isAuthenticated,
              let collab = trip.collaboration, collab.isActive, collab.role != .view else { return }
        Task {
            let encoder = JSONEncoder()
            guard let tripJSON = (try? encoder.encode(trip)).flatMap({ String(data: $0, encoding: .utf8) }) else { return }
            var body: [String: Any] = [
                "share_id": collab.shareID,
                "title": trip.title,
                "destination": trip.destination,
                "date_range": trip.dateRange,
                "trip_json": tripJSON
            ]
            if clearLedger {
                body["ledger_json"] = ""
            } else if let book = TravelLedgerStore.shared.book(linkedTo: trip.id), !book.isArchived,
                      let ledgerJSON = (try? encoder.encode(book)).flatMap({ String(data: $0, encoding: .utf8) }) {
                body["ledger_json"] = ledgerJSON
            } else {
                body["ledger_json"] = ""
            }
            _ = try? await apiRequest(path: "api/v1/companions/trip/push", method: "POST", body: body, timeout: 45)
        }
    }

    func syncLinkedLedgerIfShared(tripID: UUID?, cleared: Bool = false) {
        guard let tripID, let trip = attachedTripStore?.trip(tripID) else { return }
        syncTripIfShared(trip, clearLedger: cleared)
    }

    func leaveSharedTrip(_ trip: Trip) {
        guard VouserAccountStore.shared.isAuthenticated,
              let shareID = trip.collaboration?.shareID else { return }
        Task {
            _ = try? await apiRequest(path: "api/v1/companions/trip/manage", method: "POST",
                                      body: ["share_id": shareID, "action": "leave"])
        }
    }

    func revokeSharedTrip(_ trip: Trip, reason: String) {
        guard VouserAccountStore.shared.isAuthenticated else { return }
        Task {
            _ = try? await apiRequest(path: "api/v1/companions/trip/revoke", method: "POST",
                                      body: ["trip_id": trip.id.uuidString, "reason": reason])
        }
    }

    private func pushLocalNotification(id: String, title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let req = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    // MARK: Friends

    func lookup(uid: String) async throws -> CompanionLookupResult {
        let data = try await apiRequest(path: "api/v1/companions/lookup",
                                        queryItems: [URLQueryItem(name: "uid", value: uid.trimmed)])
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let userData = try JSONSerialization.data(withJSONObject: json?["user"] ?? [:])
        return try JSONDecoder().decode(CompanionLookupResult.self, from: userData)
    }

    func sendFriendRequest(toUID: String) async throws -> String {
        let data = try await apiRequest(path: "api/v1/companions/request", method: "POST", body: ["to_uid": toUID])
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        await sync()
        return json?["status"] as? String ?? "pending"
    }

    func respond(requestID: String, accept: Bool) async throws {
        _ = try await apiRequest(path: "api/v1/companions/respond", method: "POST",
                                 body: ["request_id": requestID, "accept": accept])
        await sync()
    }

    func removeFriend(uid: String, deleteHistory: Bool) async throws {
        _ = try await apiRequest(path: "api/v1/companions/remove", method: "POST", body: ["friend_uid": uid])
        friends.removeAll { $0.uid == uid }
        unreadCounts.removeValue(forKey: uid)
        if deleteHistory {
            if let msgs = conversations.removeValue(forKey: uid), !currentUID.isEmpty {
                let folder = filesFolder(for: currentUID)
                for m in msgs {
                    if let name = m.localFileName, !name.isEmpty {
                        try? FileManager.default.removeItem(at: folder.appending(path: name))
                    }
                }
            }
        }
        persist()
    }

    // MARK: Messaging & Files

    func markConversationOpen(_ peerUID: String?) {
        activePeerUID = peerUID
        guard let peerUID else { return }
        unreadCounts[peerUID] = 0
        let unreadIncoming = (conversations[peerUID] ?? [])
            .filter { !$0.isOutgoing && $0.readAt == nil }
            .map(\.id)
        if !unreadIncoming.isEmpty {
            Task { await markRead(peerUID: peerUID, messageIDs: unreadIncoming) }
        }
        persist()
    }

    func markRead(peerUID: String, messageIDs: [String]) async {
        guard !messageIDs.isEmpty else { return }
        if var list = conversations[peerUID] {
            let nowSec = Int(Date().timeIntervalSince1970)
            for i in list.indices where messageIDs.contains(list[i].id) {
                list[i].readAt = nowSec
            }
            conversations[peerUID] = list
            syncRevision += 1
            persist()
        }
        _ = try? await apiRequest(path: "api/v1/companions/read", method: "POST",
                                  body: ["peer_uid": peerUID, "message_ids": messageIDs])
    }

    func sendText(_ text: String, to peerUID: String) async throws {
        let clean = text.trimmed
        guard !clean.isEmpty else { return }
        let msgID = UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
        let data = try await apiRequest(path: "api/v1/companions/send", method: "POST", body: [
            "id": msgID, "to_uid": peerUID, "kind": "text", "text": clean
        ])
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let createdAt = json?["created_at"] as? Int ?? Int(Date().timeIntervalSince1970)
        let msg = CompanionMessage(id: msgID, fromUID: currentUID, toUID: peerUID, kind: .text,
                                   text: clean, createdAt: createdAt)
        var list = conversations[peerUID] ?? []
        list.append(msg)
        conversations[peerUID] = list
        persist()
    }

    func sendFile(data rawData: Data, filename: String, mimeType: String, kind: CompanionMessage.Kind, to peerUID: String) async throws {
        guard rawData.count <= AIFile.maxBytes else {
            throw AIProblem(L("文件不能超过 20 MB。", "File must be under 20 MB."))
        }
        let upData = try await apiRequest(path: "api/v1/companions/file/upload", method: "POST", body: [
            "to_uid": peerUID,
            "file_name": filename,
            "mime_type": mimeType,
            "data_base64": rawData.base64EncodedString()
        ], timeout: 90)
        guard let upJSON = try JSONSerialization.jsonObject(with: upData) as? [String: Any],
              let fileID = upJSON["file_id"] as? String else {
            throw AIProblem(L("上传文件失败。", "Failed to upload file."))
        }
        let msgID = UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
        let sendData = try await apiRequest(path: "api/v1/companions/send", method: "POST", body: [
            "id": msgID, "to_uid": peerUID, "kind": kind.rawValue, "text": filename, "file_id": fileID
        ])
        let sendJSON = try JSONSerialization.jsonObject(with: sendData) as? [String: Any]
        let createdAt = sendJSON?["created_at"] as? Int ?? Int(Date().timeIntervalSince1970)
        let expiresAt = upJSON["expires_at"] as? Int ?? (createdAt + 86400)

        // Save sender's local copy immediately
        let localName = "\(fileID)_\(filename)"
        try? rawData.write(to: filesFolder(for: currentUID).appending(path: localName), options: .atomic)

        let meta = CompanionFileMeta(fileID: fileID, fileName: filename, fileMime: mimeType,
                                     fileSize: rawData.count, savedAt: nil, expiresAt: expiresAt, deleted: false)
        let msg = CompanionMessage(id: msgID, fromUID: currentUID, toUID: peerUID, kind: kind,
                                   text: filename, file: meta, createdAt: createdAt,
                                   localFileName: localName, savedLocally: true)
        var list = conversations[peerUID] ?? []
        list.append(msg)
        conversations[peerUID] = list
        persist()
    }

    func downloadAndSaveLocally(message: CompanionMessage, peerUID: String) async throws -> URL {
        if let existing = localFileURL(for: message) {
            return existing
        }
        guard let meta = message.file else {
            throw AIProblem(L("缺少文件信息。", "Missing file metadata."))
        }
        let raw = try await apiRequest(path: "api/v1/companions/file/download",
                                       queryItems: [URLQueryItem(name: "file_id", value: meta.fileID)],
                                       timeout: 90)
        let localName = "\(meta.fileID)_\(meta.fileName)"
        let localURL = filesFolder(for: currentUID).appending(path: localName)
        try raw.write(to: localURL, options: [.atomic, .completeFileProtection])

        // Notify server that recipient saved the file -> deletes in 30 minutes
        var newExpires = meta.expiresAt
        var newSavedAt = meta.savedAt
        if let ackData = try? await apiRequest(path: "api/v1/companions/file/saved", method: "POST",
                                               body: ["file_id": meta.fileID]),
           let ack = try? JSONSerialization.jsonObject(with: ackData) as? [String: Any] {
            if let exp = ack["expires_at"] as? Int { newExpires = exp }
            if let sav = ack["saved_at"] as? Int { newSavedAt = sav }
        }
        if var list = conversations[peerUID], let idx = list.firstIndex(where: { $0.id == message.id }) {
            list[idx].localFileName = localName
            list[idx].savedLocally = true
            list[idx].file?.savedAt = newSavedAt
            list[idx].file?.expiresAt = newExpires
            conversations[peerUID] = list
            persist()
        }
        return localURL
    }

    func exportMarkdownURL(for peer: CompanionUser) -> URL? {
        let msgs = conversations[peer.uid] ?? []
        var lines: [String] = [
            "# \(L("与 \(peer.username) 的聊天记录", "Chat with \(peer.username)"))",
            "",
            "- UID: \(peer.uid)",
            "- \(L("导出时间", "Exported")): \(Date().travelText("yyyy-MM-dd HH:mm", in: .current))",
            ""
        ]
        for msg in msgs {
            let sender = msg.isOutgoing ? L("我", "Me") : peer.username
            let time = msg.date.travelText("yyyy-MM-dd HH:mm", in: .current)
            lines.append("## \(sender) · \(time)")
            if msg.kind == .text {
                lines.append(msg.text)
            } else if msg.kind == .image {
                lines.append("[\(L("图片", "Image")): \(msg.file?.fileName ?? msg.text)]")
            } else {
                lines.append("[\(L("文件", "File")): \(msg.file?.fileName ?? msg.text)]")
            }
            lines.append("")
        }
        let dir = FileManager.default.temporaryDirectory.appending(path: "VouserCompanionExports", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appending(path: "Vouser-Chat-\(peer.uid).md")
        do {
            try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }
}

// MARK: - Views

struct CompanionsListPage: View {
    @State private var store = CompanionStore.shared
    @State private var account = VouserAccountStore.shared
    @State private var showingAddFriend = false
    @State private var error: String?

    var body: some View {
        List {
            if !account.isAuthenticated {
                Section {
                    ContentUnavailableView(
                        L("请先登录账号", "Sign in required"),
                        systemImage: "person.2.slash",
                        description: Text(L("登录后即可通过 UID 添加旅行伙伴并加密收发消息与文件。",
                                            "Sign in to add travel companions by UID and exchange messages and files."))
                    )
                    Button(L("立即登录", "Sign In")) {
                        account.showingAuthSheet = true
                    }
                    .frame(maxWidth: .infinity)
                    .buttonStyle(.borderedProminent)
                }
            } else {
                if !store.incomingRequests.isEmpty {
                    Section(L("好友申请", "Friend Requests")) {
                        ForEach(store.incomingRequests) { req in
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(req.user.username).font(.headline)
                                    Text("UID \(req.user.uid)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button(L("同意", "Accept")) {
                                    Task {
                                        do { try await store.respond(requestID: req.id, accept: true) }
                                        catch { self.error = error.localizedDescription }
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                Button(L("拒绝", "Decline"), role: .destructive) {
                                    Task {
                                        do { try await store.respond(requestID: req.id, accept: false) }
                                        catch { self.error = error.localizedDescription }
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                }

                Section(L("旅行伙伴", "Companions")) {
                    if store.friends.isEmpty {
                        Text(L("还没有旅行伙伴，点击右上角「+」通过 UID 添加。",
                               "No companions yet. Tap + to add one by UID."))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(store.friends) { friend in
                            NavigationLink {
                                CompanionChatPage(peer: friend)
                            } label: {
                                friendRow(friend)
                            }
                        }
                    }
                }

                if !store.outgoingRequests.isEmpty {
                    Section(L("等待对方同意", "Pending Sent")) {
                        ForEach(store.outgoingRequests) { req in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(req.user.username).font(.subheadline.weight(.medium))
                                    Text("UID \(req.user.uid)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(L("待确认", "Pending")).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                if let err = error ?? store.lastError {
                    Section {
                        Text(err).font(.footnote).foregroundStyle(Palette.danger)
                    }
                }
            }
        }
        .settingsPage(L("旅行伙伴", "Companions"))
        .toolbar {
            if account.isAuthenticated {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("添加好友", "Add Friend"), systemImage: "person.badge.plus") {
                        showingAddFriend = true
                    }
                }
            }
        }
        .sheet(isPresented: $showingAddFriend) { AddCompanionSheet() }
        .task {
            store.loadIfNeeded()
            store.startPolling()
        }
        .refreshable {
            await store.sync()
        }
    }

    private func friendRow(_ friend: CompanionUser) -> some View {
        let unread = store.unreadCounts[friend.uid] ?? 0
        let lastMsg = store.conversations[friend.uid]?.last
        return HStack(spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                ProfileAvatar(data: Data(), name: friend.username, size: 44)
                Circle()
                    .fill(friend.online ? Palette.success : Color.secondary.opacity(0.45))
                    .frame(width: 11, height: 11)
                    .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 2))
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(friend.username).font(.headline).lineLimit(1)
                    Text(friend.presenceText).font(.caption2).foregroundStyle(friend.online ? Palette.success : .secondary)
                }
                if let lastMsg {
                    Text(lastMsg.kind == .text ? lastMsg.text : (lastMsg.kind == .image ? L("[图片]", "[Image]") : (lastMsg.kind == .tripCard ? L("[旅行卡片]", "[Trip Card]") : L("[文件] \(lastMsg.file?.fileName ?? "")", "[File] \(lastMsg.file?.fileName ?? "")"))))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text("UID \(friend.uid)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if unread > 0 {
                Text("\(unread)")
                    .font(.caption2.bold().monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Palette.accent, in: .capsule)
            }
        }
    }
}

private struct AddCompanionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var uidInput = ""
    @State private var searching = false
    @State private var result: CompanionLookupResult?
    @State private var notice: String?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section(L("通过 UID 搜索", "Search by UID")) {
                    HStack {
                        TextField(L("输入对方 UID", "Enter UID"), text: $uidInput)
                            .keyboardType(.numberPad)
                        Button(L("搜索", "Search")) {
                            performLookup()
                        }
                        .disabled(searching || uidInput.trimmed.isEmpty)
                    }
                }
                if let result {
                    Section(L("搜索结果", "Result")) {
                        HStack(spacing: 12) {
                            ProfileAvatar(data: Data(), name: result.username, size: 42)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(result.username).font(.headline)
                                Text("UID \(result.uid)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                if !result.bio.isEmpty {
                                    Text(result.bio).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                }
                            }
                            Spacer()
                            relationAction(result)
                        }
                    }
                }
                if let notice {
                    Section { Label(notice, systemImage: "checkmark.circle.fill").foregroundStyle(Palette.success) }
                }
                if let error {
                    Section { Text(error).font(.footnote).foregroundStyle(Palette.danger) }
                }
            }
            .settingsPage(L("添加旅行伙伴", "Add Companion"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("关闭", "Close")) { dismiss() }
                }
            }
        }
    }

    @ViewBuilder private func relationAction(_ user: CompanionLookupResult) -> some View {
        switch user.relation {
        case "self":
            Text(L("你自己", "You")).font(.caption).foregroundStyle(.secondary)
        case "friend":
            Text(L("已添加", "Added")).font(.caption).foregroundStyle(Palette.success)
        case "outgoing_pending":
            Text(L("等待同意", "Requested")).font(.caption).foregroundStyle(.secondary)
        case "incoming_pending":
            Text(L("待你处理", "Check Inbox")).font(.caption).foregroundStyle(Palette.amber)
        default:
            Button(L("添加", "Add")) {
                Task {
                    do {
                        let status = try await CompanionStore.shared.sendFriendRequest(toUID: user.uid)
                        notice = status == "accepted"
                            ? L("已互为好友！", "You are now connected!")
                            : L("好友申请已发送，等待对方同意。", "Friend request sent.")
                        result = CompanionLookupResult(uid: user.uid, username: user.username, bio: user.bio,
                                                       online: user.online, lastSeen: user.lastSeen,
                                                       relation: status == "accepted" ? "friend" : "outgoing_pending")
                        error = nil
                    } catch {
                        self.error = error.localizedDescription
                    }
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
    }

    private func performLookup() {
        searching = true
        result = nil
        error = nil
        notice = nil
        Task {
            defer { searching = false }
            do { result = try await CompanionStore.shared.lookup(uid: uidInput) }
            catch { self.error = error.localizedDescription }
        }
    }
}

struct CompanionChatPage: View {
    let peer: CompanionUser
    @Environment(\.dismiss) private var dismiss
    @State private var store = CompanionStore.shared
    @State private var draft = ""
    @State private var sending = false
    @State private var importingFile = false
    @State private var isDropTargeted = false
    @State private var pickingPhoto = false
    @State private var photoItem: PhotosPickerItem?
    @State private var showingRemoveConfirm = false
    @State private var previewURL: URL?
    @State private var error: String?

    private var livePeer: CompanionUser {
        store.friends.first(where: { $0.uid == peer.uid }) ?? peer
    }

    private var messages: [CompanionMessage] {
        store.conversations[peer.uid] ?? []
    }

    var body: some View {
        let _ = store.syncRevision
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(messages) { msg in
                        messageBubble(msg).id(msg.id)
                    }
                    if let error {
                        Text(error).font(.footnote).foregroundStyle(Palette.danger)
                            .padding(.top, 4)
                    }
                    Color.clear.frame(height: 1).id("chat-end")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: messages.count, initial: true) {
                withAnimation(.easeOut(duration: 0.22)) {
                    proxy.scrollTo("chat-end", anchor: .bottom)
                }
            }
            .onChange(of: store.syncRevision) {
                if let last = messages.last, !last.isOutgoing {
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo("chat-end", anchor: .bottom)
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) { inputBar }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(Palette.accent, style: StrokeStyle(lineWidth: 2.5, dash: [8, 6]))
                    .padding(10)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL, .image], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers)
        }
        .task(id: peer.uid) {
            store.markConversationOpen(peer.uid)
            while !Task.isCancelled {
                await store.sync()
                try? await Task.sleep(for: .milliseconds(1500))
            }
        }
        .background { TravelBackground() }
        .navigationTitle(livePeer.username)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 1) {
                    Text(livePeer.username).font(.headline).lineLimit(1)
                    Text(livePeer.presenceText)
                        .font(.caption2)
                        .foregroundStyle(livePeer.online ? Palette.success : .secondary)
                }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if let url = store.exportMarkdownURL(for: livePeer) {
                    ShareLink(item: url) {
                        Image(systemName: "square.and.arrow.up")
                    }
                }
                Menu {
                    Button(L("删除好友", "Remove Friend"), systemImage: "person.badge.minus", role: .destructive) {
                        showingRemoveConfirm = true
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .onAppear {
            store.markConversationOpen(peer.uid)
        }
        .onDisappear {
            if store.activePeerUID == peer.uid { store.markConversationOpen(nil) }
        }
        .fileImporter(isPresented: $importingFile, allowedContentTypes: [.item]) { res in
            do {
                let url = try res.get()
                importLocalFile(url)
            } catch {
                if (error as NSError).code != NSUserCancelledError {
                    self.error = error.localizedDescription
                }
            }
        }
        .photosPicker(isPresented: $pickingPhoto, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            photoItem = nil
            Task {
                sending = true
                defer { sending = false }
                do {
                    guard let data = try await item.loadTransferable(type: Data.self) else {
                        throw AIProblem(L("无法读取图片。", "Could not read image."))
                    }
                    let name = "photo_\(Int(Date().timeIntervalSince1970)).jpg"
                    try await store.sendFile(data: data, filename: name, mimeType: "image/jpeg", kind: .image, to: peer.uid)
                } catch {
                    self.error = error.localizedDescription
                }
            }
        }
        .confirmationDialog(L("删除好友 \(livePeer.username)？", "Remove \(livePeer.username)?"),
                            isPresented: $showingRemoveConfirm, titleVisibility: .visible) {
            Button(L("删除好友并清空聊天记录", "Remove & clear history"), role: .destructive) {
                Task {
                    do {
                        try await store.removeFriend(uid: peer.uid, deleteHistory: true)
                        dismiss()
                    } catch {
                        self.error = error.localizedDescription
                    }
                }
            }
            Button(L("仅删除好友（保留本地记录）", "Remove friend only"), role: .destructive) {
                Task {
                    do {
                        try await store.removeFriend(uid: peer.uid, deleteHistory: false)
                        dismiss()
                    } catch {
                        self.error = error.localizedDescription
                    }
                }
            }
            Button(L("取消", "Cancel"), role: .cancel) {}
        }
    }

    private func messageBubble(_ msg: CompanionMessage) -> some View {
        HStack {
            if msg.isOutgoing { Spacer(minLength: 42) }
            VStack(alignment: msg.isOutgoing ? .trailing : .leading, spacing: 4) {
                VStack(alignment: .leading, spacing: 6) {
                    if msg.kind == .text {
                        Text(msg.text).lineSpacing(3)
                    } else if msg.kind == .tripCard {
                        tripCardBubble(msg)
                    } else {
                        fileCard(msg)
                    }
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 10)
                .foregroundStyle(msg.isOutgoing ? Color.white : Palette.ink)
                .background {
                    let shape = UnevenRoundedRectangle(
                        topLeadingRadius: msg.isOutgoing ? 18 : 5,
                        bottomLeadingRadius: 18,
                        bottomTrailingRadius: 18,
                        topTrailingRadius: msg.isOutgoing ? 5 : 18
                    )
                    if msg.isOutgoing { shape.fill(Palette.accent.gradient) }
                    else { shape.fill(.regularMaterial).overlay(shape.stroke(.white.opacity(0.35), lineWidth: 0.6)) }
                }
                HStack(spacing: 4) {
                    Text(msg.date.travelText("HH:mm", in: .current))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    if msg.isOutgoing {
                        Image(systemName: msg.readAt != nil ? "checkmark.circle.fill" : "checkmark")
                            .font(.system(size: 10))
                            .foregroundStyle(msg.readAt != nil ? Palette.accent : .secondary)
                    }
                }
            }
            if !msg.isOutgoing { Spacer(minLength: 42) }
        }
    }

    @ViewBuilder private func tripCardBubble(_ msg: CompanionMessage) -> some View {
        let payload: CompanionTripCardPayload? = msg.text.data(using: .utf8).flatMap {
            try? JSONDecoder().decode(CompanionTripCardPayload.self, from: $0)
        }
        if let payload {
            VStack(alignment: .leading, spacing: 6) {
                Label(L("旅行卡片", "Trip Card"), systemImage: "suitcase.fill")
                    .font(.caption.weight(.semibold))
                    .opacity(0.85)
                Text(payload.title.trimmed.isEmpty ? payload.destination : payload.title)
                    .font(.headline)
                if !payload.destination.isEmpty {
                    Text(payload.destination).font(.caption).opacity(0.9)
                }
                if !payload.dateRange.isEmpty {
                    Text(payload.dateRange).font(.caption2.monospacedDigit()).opacity(0.8)
                }
                Text(L("由 \(payload.ownerUsername) 创建", "Created by \(payload.ownerUsername)"))
                    .font(.caption2).opacity(0.8)
                if !msg.isOutgoing {
                    if let joinedTrip = store.tripForSharedID(payload.shareID),
                       let role = joinedTrip.collaboration?.role {
                        Label(L("已加入 · \(role.label)", "Joined · \(role.label)"), systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Palette.success)
                    } else if store.appliedShareIDs.contains(payload.shareID) {
                        Label(L("已申请 · 待同意", "Requested · Pending"), systemImage: "clock.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Palette.amber)
                    } else {
                        Button {
                            Task {
                                do {
                                    let role = try await store.applyCollaboration(shareID: payload.shareID)
                                    error = role == "pending"
                                        ? L("已发送协作申请，等待对方同意。", "Collaboration request sent.")
                                        : nil
                                } catch {
                                    self.error = error.localizedDescription
                                }
                            }
                        } label: {
                            Label(L("申请协作", "Request Collaboration"), systemImage: "person.badge.plus")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }
            }
            .frame(minWidth: 190, alignment: .leading)
        } else {
            Text(L("[旅行卡片]", "[Trip Card]"))
        }
    }

    private func fileCard(_ msg: CompanionMessage) -> some View {
        let localURL = store.localFileURL(for: msg)
        return VStack(alignment: .leading, spacing: 6) {
            if msg.kind == .image, let localURL, let uiImage = UIImage(contentsOfFile: localURL.path) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 220, maxHeight: 260)
                    .clipShape(.rect(cornerRadius: 12))
            }
            HStack(spacing: 8) {
                Image(systemName: msg.kind == .image ? "photo.fill" : "doc.fill")
                VStack(alignment: .leading, spacing: 2) {
                    Text(msg.file?.fileName ?? msg.text)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(2)
                    if let size = msg.file?.fileSize {
                        Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
                            .font(.caption2)
                            .opacity(0.8)
                    }
                }
            }
            if let meta = msg.file {
                TimelineView(.periodic(from: .now, by: 30)) { tick in
                    Text(meta.retentionLabel(now: tick.date))
                        .font(.caption2.weight(.medium))
                        .opacity(0.85)
                }
            }
            if let localURL {
                ShareLink(item: localURL) {
                    Label(L("已存本地 · 分享/导出", "Saved · Share"), systemImage: "square.and.arrow.up")
                        .font(.caption.weight(.semibold))
                }
                .tint(msg.isOutgoing ? .white : Palette.accent)
            } else if msg.file?.deleted != true {
                Button {
                    Task {
                        do {
                            _ = try await store.downloadAndSaveLocally(message: msg, peerUID: peer.uid)
                        } catch {
                            self.error = error.localizedDescription
                        }
                    }
                } label: {
                    Label(L("下载并保存到本地", "Save locally"), systemImage: "arrow.down.circle.fill")
                        .font(.caption.weight(.semibold))
                }
                .tint(msg.isOutgoing ? .white : Palette.accent)
            }
        }
    }

    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Menu {
                Button(L("发送图片", "Photo"), systemImage: "photo") {
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(180))
                        pickingPhoto = true
                    }
                }
                Button(L("发送文件（≤20 MB）", "File (≤20 MB)"), systemImage: "doc") {
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(180))
                        importingFile = true
                    }
                }
            } label: {
                Image(systemName: "plus")
                    .font(.title3.weight(.medium))
                    .frame(width: 38, height: 38)
                    .background(.thinMaterial, in: .circle)
            }
            .disabled(sending)

            TextField(L("发消息…", "Message…"), text: $draft, axis: .vertical)
                .lineLimit(1...5)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)

            Button {
                let text = draft
                draft = ""
                sending = true
                Task {
                    defer { sending = false }
                    do { try await store.sendText(text, to: peer.uid) }
                    catch {
                        draft = text
                        self.error = error.localizedDescription
                    }
                }
            } label: {
                Image(systemName: "arrow.up")
                    .font(.body.bold())
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(Palette.accent, in: .circle)
            }
            .disabled(sending || draft.trimmed.isEmpty)
            .opacity(sending || draft.trimmed.isEmpty ? 0.38 : 1)
        }
        .padding(10)
        .glassEffect(.regular, in: .rect(cornerRadius: 29))
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    private func importLocalFile(_ url: URL) {
        let granted = url.startAccessingSecurityScopedResource()
        // Copy safely to a temp file immediately while the security-scoped URL is accessible.
        let ext = url.pathExtension
        let tempCopy = FileManager.default.temporaryDirectory
            .appending(path: "vouser-send-\(UUID().uuidString)" + (ext.isEmpty ? "" : ".\(ext)"))
        var copied = false
        var coordError: NSError?
        var copyError: Error?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &coordError) { readURL in
            do {
                let info = try? readURL.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
                if info?.isDirectory == true {
                    copyError = AIProblem(L("暂不支持直接发送文件夹。", "Folders are not supported."))
                    return
                }
                if let size = info?.fileSize, size > AIFile.maxBytes {
                    copyError = AIProblem(L("请选择不超过 20 MB 的文件。", "Choose a file up to 20 MB."))
                    return
                }
                try FileManager.default.copyItem(at: readURL, to: tempCopy)
                copied = true
            } catch {
                copyError = error
            }
        }
        if granted { url.stopAccessingSecurityScopedResource() }
        if let err = copyError ?? coordError {
            try? FileManager.default.removeItem(at: tempCopy)
            self.error = err.localizedDescription
            return
        }
        guard copied else {
            self.error = L("无法读取所选文件。", "Could not read selected file.")
            return
        }
        let originalName = url.lastPathComponent
        sendTempFile(tempCopy, displayName: originalName)
    }

    private func sendTempFile(_ tempURL: URL, displayName: String) {
        let ext = (displayName as NSString).pathExtension.lowercased()
        let allowedExts: Set<String> = [
            "pdf", "jpg", "jpeg", "png", "heic", "webp", "gif",
            "txt", "md", "rtf", "json", "csv", "html", "htm", "xml"
        ]
        let type = UTType(filenameExtension: ext)
        let allowedUTTypes: [UTType] = [.pdf, .image, .text, .plainText, .utf8PlainText, .rtf, .json, .commaSeparatedText, .html, .xml]
        let typeOK = allowedExts.contains(ext) || (type.map { t in allowedUTTypes.contains { t.conforms(to: $0) } } ?? false)
        guard typeOK else {
            try? FileManager.default.removeItem(at: tempURL)
            self.error = L("仅支持常见的 PDF、图片或文本文件（≤20 MB）。", "Only common PDF, image or text files (≤20 MB) are supported.")
            return
        }
        Task {
            defer { try? FileManager.default.removeItem(at: tempURL) }
            do {
                let data = try Data(contentsOf: tempURL)
                guard !data.isEmpty else {
                    self.error = L("文件内容为空。", "File is empty.")
                    return
                }
                guard data.count <= AIFile.maxBytes else {
                    self.error = L("请选择不超过 20 MB 的文件。", "Choose a file up to 20 MB.")
                    return
                }
                let mime = type?.preferredMIMEType ?? "application/octet-stream"
                let kind: CompanionMessage.Kind = (type?.conforms(to: .image) == true) ? .image : .file
                sending = true
                defer { sending = false }
                try await store.sendFile(data: data, filename: displayName, mimeType: mime, kind: kind, to: peer.uid)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            provider.loadFileRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { tempURL, _ in
                guard let tempURL else { return }
                let name = tempURL.lastPathComponent
                let ext = tempURL.pathExtension
                let copyURL = FileManager.default.temporaryDirectory
                    .appending(path: "vouser-drop-\(UUID().uuidString)" + (ext.isEmpty ? "" : ".\(ext)"))
                do {
                    try FileManager.default.copyItem(at: tempURL, to: copyURL)
                    Task { @MainActor in
                        sendTempFile(copyURL, displayName: name)
                    }
                } catch {
                    Task { @MainActor in
                        self.error = L("无法读取拖入的文件。", "Could not read dropped file.")
                    }
                }
            }
            return true
        }
        if provider.canLoadObject(ofClass: UIImage.self) {
            provider.loadObject(ofClass: UIImage.self) { object, _ in
                guard let image = object as? UIImage,
                      let data = image.jpegData(compressionQuality: 0.85) else { return }
                let name = "photo_\(Int(Date().timeIntervalSince1970)).jpg"
                Task { @MainActor in
                    sending = true
                    defer { sending = false }
                    do {
                        try await store.sendFile(data: data, filename: name, mimeType: "image/jpeg", kind: .image, to: peer.uid)
                    } catch {
                        self.error = error.localizedDescription
                    }
                }
            }
            return true
        }
        return false
    }
}

// MARK: - Trip Sharing & Collaboration Sheets

struct TripCollaborationManageSheet: View {
    let trip: Trip
    @Environment(TripStore.self) private var tripStore
    @Environment(\.dismiss) private var dismiss
    @State private var companions = CompanionStore.shared
    @State private var selectedUIDs: Set<String> = []
    @State private var sentUIDs: Set<String> = []
    @State private var busy = false
    @State private var notice: String?
    @State private var error: String?

    private var liveTrip: Trip { tripStore.trip(trip.id) ?? trip }
    private var collab: TripCollaborationMeta? { liveTrip.collaboration }

    var body: some View {
        NavigationStack {
            Form {
                if let collab, collab.role != .owner {
                    Section(L("协作信息", "Collaboration")) {
                        LabeledContent(L("创建者", "Owner"), value: collab.ownerUsername)
                        LabeledContent(L("当前权限", "Permission"), value: collab.role.label)
                    }
                } else {
                    if let collab, collab.isActive {
                        if !collab.pendingCollaborators.isEmpty {
                            Section(L("待审批的协作申请", "Pending Requests")) {
                                ForEach(collab.pendingCollaborators) { person in
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(person.username).font(.subheadline.weight(.semibold))
                                            Text("UID \(person.uid)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Button(L("协作", "Edit")) {
                                            manage(action: "approve_edit", targetUID: person.uid)
                                        }.buttonStyle(.borderedProminent).controlSize(.small)
                                        Button(L("仅看", "View")) {
                                            manage(action: "approve_view", targetUID: person.uid)
                                        }.buttonStyle(.bordered).controlSize(.small)
                                        Button(L("拒绝", "Reject"), role: .destructive) {
                                            manage(action: "remove", targetUID: person.uid)
                                        }.buttonStyle(.bordered).controlSize(.small)
                                    }
                                }
                            }
                        }

                        if !collab.activeCollaborators.isEmpty {
                            Section(L("当前协作者与查看者", "Collaborators")) {
                                ForEach(collab.activeCollaborators) { person in
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(person.username).font(.subheadline.weight(.semibold))
                                            Text(person.roleLabel).font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Menu(person.roleLabel) {
                                            Button(L("允许协作编辑", "Can Edit")) {
                                                manage(action: "set_edit", targetUID: person.uid)
                                            }
                                            Button(L("限制仅查看", "View Only")) {
                                                manage(action: "set_view", targetUID: person.uid)
                                            }
                                            Button(L("移除该协作者", "Remove"), role: .destructive) {
                                                manage(action: "remove", targetUID: person.uid)
                                            }
                                        }
                                        .font(.caption.weight(.semibold))
                                    }
                                }
                            }
                        }
                    }

                    Section(L("发送卡片给旅行伙伴", "Send Card to Friends")) {
                        if companions.friends.isEmpty {
                            Text(L("暂无好友，请先在「我的 → 旅行伙伴」添加好友。",
                                   "No friends yet. Add friends in Profile → Companions first."))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(companions.friends) { friend in
                                let badge = shareStatusBadge(for: friend.uid)
                                Button {
                                    if selectedUIDs.contains(friend.uid) { selectedUIDs.remove(friend.uid) }
                                    else { selectedUIDs.insert(friend.uid) }
                                } label: {
                                    HStack(spacing: 8) {
                                        Text(friend.username).foregroundStyle(Palette.ink)
                                        if let badge {
                                            Text(badge.label)
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(badge.color)
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 3)
                                                .background(badge.color.opacity(0.14), in: .capsule)
                                        }
                                        Spacer()
                                        Image(systemName: selectedUIDs.contains(friend.uid) ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(selectedUIDs.contains(friend.uid) ? Palette.accent : .secondary)
                                    }
                                }
                            }
                            Button {
                                sendToSelected()
                            } label: {
                                HStack {
                                    Label(L("发送旅行卡片", "Send Trip Card"), systemImage: "paperplane.fill")
                                    Spacer()
                                    if busy { ProgressView() }
                                }
                            }
                            .disabled(busy || selectedUIDs.isEmpty)
                        }
                    }

                    if let collab, collab.isActive {
                        Section {
                            Button(L("关闭共享协作（撤销全部权限）", "Stop Sharing & Revoke All"), role: .destructive) {
                                manage(action: "close", targetUID: nil)
                            }
                            .disabled(busy)
                        }
                    }
                }

                if let notice {
                    Section { Label(notice, systemImage: "checkmark.circle.fill").foregroundStyle(Palette.success) }
                }
                if let error {
                    Section { Text(error).font(.footnote).foregroundStyle(Palette.danger) }
                }
            }
            .settingsPage(L("分享与协作", "Share & Collaborate"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("完成", "Done")) { dismiss() }
                }
            }
            .task {
                companions.loadIfNeeded()
                await companions.sync()
            }
        }
    }

    private func shareStatusBadge(for uid: String) -> (label: String, color: Color)? {
        if let person = collab?.collaborators.first(where: { $0.uid == uid }) {
            switch person.role {
            case "edit": return (L("已同意 · 协作", "Accepted · Edit"), Palette.success)
            case "view": return (L("已同意 · 仅看", "Accepted · View"), Palette.accent)
            case "pending": return (L("已申请 · 待审批", "Requested"), Palette.amber)
            case "revoked": return (L("已拒绝/移除", "Declined/Removed"), Palette.danger)
            default: break
            }
        }
        if sentUIDs.contains(uid) || hasSentTripCard(to: uid) {
            return (L("已分享 · 待接收", "Sent · Pending"), Palette.amber)
        }
        return nil
    }

    private func hasSentTripCard(to uid: String) -> Bool {
        let msgs = companions.conversations[uid] ?? []
        return msgs.contains { msg in
            guard msg.kind == .tripCard, msg.isOutgoing,
                  let data = msg.text.data(using: .utf8),
                  let card = try? JSONDecoder().decode(CompanionTripCardPayload.self, from: data) else {
                return false
            }
            return card.tripID == liveTrip.id.uuidString
        }
    }

    private func sendToSelected() {
        busy = true
        error = nil
        notice = nil
        let targets = Array(selectedUIDs)
        Task {
            defer { busy = false }
            do {
                _ = try await companions.shareTrip(liveTrip, to: targets)
                sentUIDs.formUnion(targets)
                selectedUIDs.removeAll()
                notice = L("旅行卡片已发送给所选好友。", "Trip card sent to selected friends.")
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func manage(action: String, targetUID: String?) {
        guard let shareID = collab?.shareID else { return }
        busy = true
        error = nil
        notice = nil
        Task {
            defer { busy = false }
            do {
                _ = try await companions.manageCollaboration(shareID: shareID, action: action, targetUID: targetUID)
                notice = action == "close"
                    ? L("已关闭共享协作并撤销所有协作者权限。", "Sharing closed and access revoked.")
                    : L("协作权限已更新。", "Permissions updated.")
                if action == "close" { dismiss() }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
