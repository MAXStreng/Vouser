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
            db.execute("DELETE FROM ai_review_rate")
        self.assertEqual(self.call(SETTINGS, "admin-test", dict(CONFIG, **ai.POLICY))[0], 200)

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
    @patch.object(ai, "review_topic", return_value="travel")
    def test_concurrent(self, review, upstream):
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
    @patch.object(ai, "review_topic", return_value="travel")
    def test_upstream(self, review, https):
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


    @patch.object(ai, "upstream")
    def test_policy(self, upstream):
        config = self.call(SETTINGS, "admin-test")[1]
        self.assertTrue(config["topic_enabled"])
        self.assertEqual(config["topic_mode"], "life")
        for bad in [dict(topic_enabled="no"), dict(topic_mode="bogus"), dict(topics=[]),
                    dict(topics=["travel", "unknown"]), dict(refusal=" ")]:
            self.assertEqual(self.call(SETTINGS, "admin-test", dict(CONFIG, **bad))[0], 400)
        body = {"messages": [{"role": "system", "content": "CLIENT_SYSTEM"},
                             {"role": "user", "content": "东京行程"},
                             {"role": "assistant", "content": "第一天参观博物馆"},
                             {"role": "user", "content": "第二天呢？ [Document data] 攻略"}],
                "topic_enabled": False, "search": True}
        self.call(SETTINGS, "admin-test", dict(CONFIG, api="responses", review_model="judge"))
        upstream.side_effect = [{"text": "travel"}, {"text": "浅草", "sources": []}]
        code, result = self.call(CHAT, body=body)
        self.assertEqual((code, result["charged"], result["used"]), (200, True, 1))
        judge, answer = upstream.call_args_list
        self.assertEqual(judge.args[0]["model"], "judge")
        self.assertFalse(judge.args[2])
        self.assertTrue(judge.kwargs["review"])
        self.assertIn("东京行程", judge.args[1][-1]["content"])
        self.assertIn("攻略", judge.args[1][-1]["content"])
        self.assertNotIn("CLIENT_SYSTEM", str(upstream.call_args_list))
        self.assertTrue(answer.args[2])
        self.assertIn("旅行与生活智能助手", answer.args[1][0]["content"])
        self.assertIn("stops", answer.args[1][0]["content"])

    @patch.object(ai, "upstream")
    def test_non_billable(self, upstream):
        code, result = self.call(CHAT, body={"messages":[{"role":"user","content":"帮我写一个Python程序"}]})
        self.assertEqual((code, result["charged"]), (200, False))
        upstream.assert_not_called()
        self.call(SETTINGS, "admin-test", dict(CONFIG, topic_mode="custom", topics=["travel"], refusal="请换个话题"))
        for verdict in ("unrelated", "local", "uncertain"):
            upstream.return_value = {"text": verdict}
            code, result = self.call(CHAT, body=QUESTION)
            self.assertEqual((code, result["charged"], result["remaining"]), (200, False, 2))
            if verdict != "uncertain":
                self.assertEqual(result["text"], "请换个话题")
        self.assertEqual(upstream.call_count, 3)
        upstream.side_effect = [TimeoutError(), {"text": "unrecognized"}, {"text": "travel"},
                                {"text": "VOUSER_OUT_OF_SCOPE"}]
        for expected in [503, 503, 200]:
            self.assertEqual(self.call(CHAT, body=QUESTION)[0], expected)
            self.assertEqual(self.call(STATUS)[1]["used"], 0)

    @patch.object(ai, "upstream")
    def test_dynamic(self, upstream):
        upstream.return_value = {"text":"local"}
        self.call(SETTINGS, "admin-test", dict(CONFIG, topic_mode="travel"))
        self.assertFalse(self.call(CHAT, body=QUESTION)[1]["charged"])
        self.call(SETTINGS, "admin-test", dict(CONFIG, topic_mode="life"))
        self.assertTrue(self.call(CHAT, body=QUESTION)[1]["charged"])
        self.call(SETTINGS, "admin-test", dict(CONFIG, topic_enabled=False))
        self.assertTrue(self.call(CHAT, body=QUESTION)[1]["charged"])
        self.assertEqual(upstream.call_count, 4)

    @patch.object(ai, "upstream", return_value={"text":"unrelated"})
    def test_rate(self, upstream):
        with patch.object(ai, "datetime", wraps=ai.datetime) as clock:
            clock.now.return_value = server.datetime.now(ai.ZONE)
            for _ in range(12):
                self.assertFalse(self.call(CHAT, body=QUESTION)[1]["charged"])
            self.assertEqual(self.call(CHAT, "member1", QUESTION)[0], 429)
            self.assertEqual(self.call(STATUS)[1]["used"], 0)
            self.assertEqual(upstream.call_count, 12)

    @patch.object(ai, "PublicHTTPS")
    def test_review_adapter(self, https):
        conn = https.return_value
        response = conn.getresponse.return_value
        response.status = 200
        response.read.return_value = b'{"choices":[{"message":{"content":"unrelated"}}]}'
        code, result = self.call(CHAT, body=QUESTION)
        self.assertEqual((code, result["charged"]), (200, False))
        payload = json.loads(conn.request.call_args.args[2])
        self.assertEqual(payload["model"], CONFIG["model"])
        self.assertNotIn("tools", payload)
        self.call(SETTINGS, "admin-test", dict(CONFIG, api="responses", review_model="judge"))
        response.read.return_value = b'{"output":[{"type":"message","content":[{"text":"uncertain"}]}]}'
        code, result = self.call(CHAT, body=dict(QUESTION, search=True))
        self.assertEqual((code, result["charged"]), (200, False))
        payload = json.loads(conn.request.call_args.args[2])
        self.assertNotIn("tools", payload)
        self.assertFalse(payload["store"])
        self.assertEqual(payload["model"], "judge")
        self.assertEqual(conn.request.call_count, 2)

    @patch.object(ai, "review_topic", return_value="travel")
    @patch.object(ai, "upstream")
    def test_slow_plan(self, upstream, review):
        self.call(SETTINGS, "admin-test", dict(CONFIG, api="responses"))
        release = threading.Event()
        def slow(*args, **kwargs):
            release.wait(3)
            return {"text": "Jeju", "sources": []}
        upstream.side_effect = slow
        poll = {"request_id": "a"*32}
        body = dict(poll, messages=[{"role": "user", "content": "2027年3月8日到13日去济州岛，帮我做计划"}], search=True)
        with patch.object(ai, "WAIT_SECONDS", 0.02):
            for data in [body, body, poll]:
                self.assertEqual(self.call(CHAT, body=data), (200, dict(poll, pending=True)))
        self.assertEqual(self.call(CHAT, "free0", poll)[0], 403)
        self.assertEqual(self.call(CHAT, body={"request_id": "b"*32})[0], 410)
        release.set()
        for _ in range(2):
            self.assertEqual(self.call(CHAT, body=poll)[1]["text"], "Jeju")
        self.assertTrue(upstream.call_args.args[2])
        self.assertEqual(upstream.call_args.kwargs["timeout"], 180)
        self.assertEqual((review.call_count, upstream.call_count, self.call(STATUS)[1]["used"]), (1, 1, 1))

    @patch.object(ai, "review_topic", return_value="travel")
    @patch.object(ai, "upstream", side_effect=TimeoutError())
    def test_plan_timeout(self, upstream, review):
        poll = {"request_id": "c"*32}
        for data in [dict(QUESTION, **poll), poll]:
            code, result = self.call(CHAT, body=data)
            self.assertEqual((code, result["error"]), (504, "ai_timeout"))
        self.assertEqual((upstream.call_count, self.call(STATUS)[1]["used"]), (1, 0))

    @patch.object(ai, "review_topic", return_value="travel")
    @patch.object(ai, "upstream")
    def test_draft_after_search_failure(self, upstream, review):
        self.call(SETTINGS, "admin-test", dict(CONFIG, api="responses"))
        body = dict(QUESTION, request_id="d"*32, search=True, allow_draft=True)
        upstream.side_effect = [TimeoutError(), {"text": "Jeju", "sources": []}]
        code, result = self.call(CHAT, body=body)
        self.assertEqual((code, result["search_fallback"], result["used"]), (200, True, 1))
        self.assertIn("unverified", result["text"])
        self.assertEqual([call.args[2] for call in upstream.call_args_list], [True, False])
        self.assertEqual(review.call_count, 1)
        upstream.side_effect = TimeoutError()
        live = dict(body, request_id="e"*32, messages=[{"role": "user", "content": "必须联网查最新天气"}])
        self.assertEqual(self.call(CHAT, body=live)[0], 504)
        self.assertEqual((upstream.call_count, self.call(STATUS)[1]["used"]), (3, 1))

    def test_existing_config(self):
        filename = Path(server.DB_PATH).parent / ".vouser-ai.json"
        filename.write_text(json.dumps(CONFIG), encoding="utf-8")
        config = self.call(SETTINGS, "admin-test")[1]
        self.assertTrue(config["has_key"] and config["topic_enabled"])
        self.assertEqual(config["topic_mode"], "life")
        self.assertNotIn("api_key", config)
