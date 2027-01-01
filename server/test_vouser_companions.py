import base64
import os
import sqlite3
import tempfile
import time
import unittest

import vouser_companions as vc


class CompanionsTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        vc.FILES_DIR = os.path.join(self.tmp.name, "files")
        self.conn = sqlite3.connect(":memory:")
        self.conn.row_factory = sqlite3.Row
        self.conn.executescript(
            """
            CREATE TABLE users (
                uid TEXT PRIMARY KEY,
                username TEXT NOT NULL,
                bio TEXT NOT NULL DEFAULT ''
            );
            """
        )
        self.conn.executescript(vc.SCHEMA)
        self.conn.execute("INSERT INTO users(uid, username, bio) VALUES ('10001', 'Alice', 'Hi')")
        self.conn.execute("INSERT INTO users(uid, username, bio) VALUES ('10002', 'Bob', 'Yo')")

    def tearDown(self):
        self.conn.close()
        self.tmp.cleanup()

    def test_friend_request_accept_message_receipt_and_file_retention(self):
        res = vc.send_request(self.conn, "10001", {"to_uid": "10002"})
        self.assertEqual(res["status"], "pending")

        state_bob = vc.get_state(self.conn, "10002")
        self.assertEqual(len(state_bob["incoming_requests"]), 1)
        req_id = state_bob["incoming_requests"][0]["id"]

        vc.respond_request(self.conn, "10002", {"request_id": req_id, "accept": True})
        self.assertEqual(len(vc.get_state(self.conn, "10001")["friends"]), 1)

        # Upload a file (unsaved TTL = 24h)
        payload = base64.b64encode(b"Jeju guide content").decode("ascii")
        up = vc.upload_file(self.conn, "10001", {
            "to_uid": "10002",
            "file_name": "guide.md",
            "mime_type": "text/markdown",
            "data_base64": payload,
        })
        self.assertGreaterEqual(up["expires_at"] - int(time.time()), 23 * 3600)

        sent = vc.send_message(self.conn, "10001", {
            "to_uid": "10002",
            "kind": "file",
            "text": "guide.md",
            "file_id": up["file_id"],
        })
        self.assertTrue(sent["ok"])

        # Bob syncs and gets the message + read receipt
        synced = vc.sync(self.conn, "10002", [up["file_id"]])
        self.assertEqual(len(synced["messages"]), 1)
        vc.mark_read(self.conn, "10002", {"peer_uid": "10001", "message_ids": [sent["id"]]})
        alice_sync = vc.sync(self.conn, "10001", [up["file_id"]])
        self.assertEqual(len(alice_sync["receipts"]), 1)

        # Bob saves file locally -> server shortens TTL to 30 min
        saved = vc.mark_file_saved(self.conn, "10002", {"file_id": up["file_id"]})
        self.assertLessEqual(saved["expires_at"] - int(time.time()), 30 * 60 + 2)

        # Simulate expiration -> file removed from disk
        self.conn.execute("UPDATE companion_files SET expires_at = ? WHERE id = ?", (int(time.time()) - 1, up["file_id"]))
        self.assertEqual(vc.cleanup_expired_files(self.conn), 1)
        with self.assertRaises(vc.CompanionProblem):
            vc.download_file(self.conn, "10002", up["file_id"])

        # Remove friend cleans up friendship
        vc.remove_friend(self.conn, "10001", {"friend_uid": "10002"})
        self.assertEqual(len(vc.get_state(self.conn, "10001")["friends"]), 0)

    def test_trip_share_collab_permissions_and_revoke(self):
        # Become friends first
        r = vc.send_request(self.conn, "10001", {"to_uid": "10002"})
        req_id = vc.get_state(self.conn, "10002")["incoming_requests"][0]["id"]
        vc.respond_request(self.conn, "10002", {"request_id": req_id, "accept": True})

        # Alice shares trip card + bound ledger
        shared = vc.share_trip(self.conn, "10001", {
            "trip_id": "trip-jeju-1",
            "title": "济州岛五日游",
            "destination": "济州岛",
            "date_range": "2027-03-11 – 2027-03-15",
            "trip_json": '{"title":"济州岛五日游"}',
            "ledger_json": '{"name":"济州岛账本"}',
            "recipient_uids": ["10002"],
        })
        share_id = shared["share"]["share_id"]
        self.assertEqual(shared["sent_to"], ["10002"])

        # Bob receives trip_card message and applies to collaborate
        bob_sync = vc.sync(self.conn, "10002")
        self.assertEqual(len(bob_sync["messages"]), 1)
        self.assertEqual(bob_sync["messages"][0]["kind"], "trip_card")
        applied = vc.apply_trip_collab(self.conn, "10002", {"share_id": share_id})
        self.assertEqual(applied["role"], "pending")

        # Pending collaborator cannot edit
        with self.assertRaises(vc.CompanionProblem) as ctx:
            vc.push_trip_update(self.conn, "10002", {"share_id": share_id, "trip_json": '{"title":"hacked"}'})
        self.assertEqual(ctx.exception.status, 403)

        # Alice approves Bob as editor
        vc.manage_trip_collab(self.conn, "10001", {"share_id": share_id, "action": "approve_edit", "target_uid": "10002"})
        bob_edit = vc.push_trip_update(self.conn, "10002", {"share_id": share_id, "trip_json": '{"title":"济州岛五日游·更新"}'})
        self.assertEqual(bob_edit["share"]["version"], 3)

        # Alice restricts Bob to view-only
        vc.manage_trip_collab(self.conn, "10001", {"share_id": share_id, "action": "set_view", "target_uid": "10002"})
        with self.assertRaises(vc.CompanionProblem) as ctx2:
            vc.push_trip_update(self.conn, "10002", {"share_id": share_id, "trip_json": '{"title":"nope"}'})
        self.assertEqual(ctx2.exception.status, 403)

        # Alice approves Bob again, then Bob leaves the trip voluntarily
        vc.manage_trip_collab(self.conn, "10001", {"share_id": share_id, "action": "approve_edit", "target_uid": "10002"})
        vc.push_trip_update(self.conn, "10002", {"share_id": share_id, "ledger_json": ""})
        after_clear = vc.sync_trips(self.conn, "10001")
        self.assertIsNone(after_clear["shared_trips"][0]["ledger_json"])
        vc.manage_trip_collab(self.conn, "10002", {"share_id": share_id, "action": "leave"})
        self.assertEqual(len(vc.sync_trips(self.conn, "10002")["shared_trips"]), 0)

        # Alice deletes/archives trip -> Bob receives revoked_trips signal
        vc.manage_trip_collab(self.conn, "10001", {"share_id": share_id, "action": "approve_edit", "target_uid": "10002"})
        vc.revoke_trip(self.conn, "10001", {"trip_id": "trip-jeju-1", "reason": "deleted"})
        bob_trips = vc.sync_trips(self.conn, "10002")
        self.assertEqual(len(bob_trips["shared_trips"]), 0)
        self.assertEqual(len(bob_trips["revoked_trips"]), 1)
        self.assertEqual(bob_trips["revoked_trips"][0]["trip_id"], "trip-jeju-1")


if __name__ == "__main__":
    unittest.main()
