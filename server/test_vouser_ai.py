"""Run with python -m unittest test_vouser_ai.py; uses only temporary data and mock upstreams."""
import json
import tempfile
import threading
import unittest
from concurrent.futures import ThreadPoolExecutor
from contextlib import closing
from http.client import HTTPConnection
from pathlib import Path
from unittest.mock import patch

import vouser_server as server
import vouser_ai as ai

SETTINGS = "/api/v1/admin/settings/ai"
CHAT = "/api/v1/ai/chat"
STATUS = "/api/v1/ai/status"
QUESTION = {"messages": [{"role": "user", "content": "Plan my trip"}]}
CONFIG = dict(enabled=True, provider="Example", base_url="https://example.org/v1",
              api="chat", model="mock", api_key="dummy-test-secret", daily_limit=2)


class ProxyTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        cls.original = server.DB_PATH
        server.DB_PATH = str(Path(cls.tmp.name) / "test.db")
        server.init_db()
        with closing(server.get_conn()) as db, db:
            for uid, plan, expiry in [("member", "lifetime", None), ("free", "free", None),
                                      ("expired", "monthly", "2020-01-01T00:00:00Z")]:
                db.execute("""INSERT INTO users(uid,provider,provider_key,username,is_member,
                           membership_plan,membership_expires_at,created_at,updated_at)
                           VALUES (?,'test',?,?,?,?,?,'','')""", (uid, uid, uid, plan != "free", plan, expiry))
                for i in range(2):
                    db.execute("INSERT INTO sessions VALUES (?,?,?,'','','','','')", (uid + str(i), uid, str(i)))
        server._ADMIN_TOKENS["admin-test"] = 9999999999
        cls.http = server.ThreadingHTTPServer(("127.0.0.1", 0), server.VouserHandler)
        cls.thread = threading.Thread(target=cls.http.serve_forever, daemon=True)
        cls.thread.start()

    @classmethod
    def tearDownClass(cls):
        cls.http.shutdown()
        cls.http.server_close()
        cls.thread.join()
        server._ADMIN_TOKENS.pop("admin-test")
        server.DB_PATH = cls.original
        cls.tmp.cleanup()

    def call(self, path, token="member0", body=None):
        with closing(HTTPConnection(*self.http.server_address, timeout=10)) as client:
            headers = {"X-Admin-Token": token} if token == "admin-test" else {"Authorization": "Bearer " + token}
            client.request("GET" if body is None else "POST", path,
                           None if body is None else json.dumps(body), headers)
            response = client.getresponse()
            return response.status, json.loads(response.read())

    def setUp(self):
        with closing(server.get_conn()) as db, db:
            db.execute("DELETE FROM ai_usage")
        self.assertEqual(self.call(SETTINGS, "admin-test", CONFIG)[0], 200)

    def test_settings(self):
        self.assertEqual(self.call(SETTINGS)[0], 401)
        self.assertEqual(self.call(SETTINGS, "member0", CONFIG)[0], 401)
        code, config = self.call(SETTINGS, "admin-test")
        self.assertTrue(config["has_key"])
        self.assertNotIn("api_key", config)
        self.assertEqual(self.call(SETTINGS, "admin-test", dict(config, model="new"))[0], 200)
        self.assertEqual(ai.settings(server.DB_PATH)["api_key"], CONFIG["api_key"])
        for update in [dict(daily_limit=-1), dict(daily_limit=True), dict(api="invalid"),
                       dict(base_url="http://example.org"), dict(base_url="https://another.example.org")]:
            self.assertEqual(self.call(SETTINGS, "admin-test", dict(config, **update))[0], 400)
        code, deleted = self.call(SETTINGS, "admin-test", dict(config, enabled=False, clear_key=True))
        self.assertFalse(deleted["has_key"])
        self.assertEqual(self.call(CHAT, body=QUESTION)[0], 503)

    def test_access(self):
        for token, status in [("missing", 401), ("expired0", 403), ("free1", 403)]:
            self.assertEqual(self.call(CHAT, token, QUESTION)[0], status)
            self.assertEqual(self.call(STATUS, token)[0], status)
        self.assertEqual(self.call(CHAT, body=dict(QUESTION, search=True))[0], 400)
        self.assertEqual(self.call(CHAT, body={})[0], 400)
        self.assertNotIn("api_key", self.call(STATUS)[1])

    @patch.object(ai, "upstream", return_value={"text": "ok", "sources": []})
    def test_concurrent(self, upstream):
        with ThreadPoolExecutor(max_workers=5) as pool:
            codes = list(pool.map(lambda i: self.call(CHAT, "member" + str(i % 2), QUESTION)[0], range(8)))
        self.assertEqual(sorted(codes), [200]*2 + [429]*6)
        self.assertEqual(upstream.call_count, 2)
        self.call(SETTINGS, "admin-test", dict(CONFIG, daily_limit=3))
        self.assertEqual(self.call(STATUS)[1]["remaining"], 1)
        with closing(server.get_conn()) as db, db:
            db.execute("UPDATE ai_usage SET day='2000-01-01'")
        self.assertEqual(self.call(STATUS)[1]["remaining"], 3)

    @patch.object(ai, "PublicHTTPS")
    def test_upstream(self, https):
        conn = https.return_value
        response = conn.getresponse.return_value
        response.status = 500
        self.assertEqual(self.call(CHAT, body=QUESTION)[0], 502)
        response.status = 200
        response.read.return_value = b'{"choices":[{"message":{"content":"ok"}}]}'
        code, reply = self.call(CHAT, body=dict(QUESTION, model="ignored", base_url="ignored"))
        self.assertEqual((code, reply["remaining"]), (200, 1))
        _, path, raw, headers = conn.request.call_args.args
        self.assertEqual(path, "/v1/chat/completions")
        self.assertEqual(json.loads(raw)["model"], "mock")
        self.assertEqual(headers["Authorization"], "Bearer " + CONFIG["api_key"])
        self.call(SETTINGS, "admin-test", dict(CONFIG, api="responses"))
        response.read.return_value = b'{"output":[]}'
        self.assertEqual(self.call(CHAT, body=dict(QUESTION, search=True))[0], 502)
        response.read.return_value = json.dumps({"output": [
            {"type":"web_search_call","status":"completed"},
            {"type":"message","content":[{"text":"Answer","annotations":[{"url":"https://example.org"}]}]}
        ]}).encode()
        code, reply = self.call(CHAT, body=dict(QUESTION, search=True))
        self.assertEqual((code, reply["remaining"], reply["sources"]), (200, 0, ["https://example.org"]))
        self.assertEqual(conn.request.call_args.args[1], "/v1/responses")

