"""Tests for omlx_stats.py.

python3 test_omlx_stats.py
"""

import gc
import http.server
import json
import os
import tempfile
import threading
import unittest
import warnings

import omlx_stats

HEALTH = {
    "status": "healthy",
    "engine_pool": {
        "model_count": 5,
        "loaded_count": 1,
        "final_ceiling": 47590157460,
        "current_model_memory": 23535950307,
    },
}

STATS = {
    "total_requests": 12,
    "per_model": {
        "Qwen-8bit": {
            "prompt_tokens": 1000,
            "completion_tokens": 200,
            "cached_tokens": 300,
            "requests": 12,
            "prefill_duration": 1.5,
            "generation_duration": 20.25,
        }
    },
}


STATUS = {
    "status": "ok",
    "version": "0.8.5",
    "uptime_seconds": 3600.5,
    "models_loading": 1,
    "active_requests": 2,
    "waiting_requests": 3,
    "loaded_models": ["Qwen-8bit", 'odd"name'],
}


class Page(http.server.BaseHTTPRequestHandler):
    """A stand-in oMLX: /api/status answers only the key "good"."""

    def do_GET(self):
        if self.headers.get("Authorization") != "Bearer good":
            self.send_response(401)
            self.end_headers()
            return
        self.send_response(200)
        self.end_headers()
        self.wfile.write(json.dumps(STATUS).encode())

    def log_message(self, *args):
        pass


class RenderTest(unittest.TestCase):
    def test_the_status_page_adds_the_live_numbers(self):
        lines = omlx_stats.render(HEALTH, STATUS, None).splitlines()
        self.assertIn('omlx_info{version="0.8.5"} 1', lines)
        self.assertIn("omlx_uptime_seconds 3600.5", lines)
        self.assertIn("omlx_models_loading 1", lines)
        self.assertIn("omlx_requests_active 2", lines)
        self.assertIn("omlx_requests_waiting 3", lines)

    def test_each_loaded_model_is_named(self):
        lines = omlx_stats.render(HEALTH, STATUS, None).splitlines()
        self.assertIn('omlx_model_loaded{model="Qwen-8bit"} 1', lines)
        self.assertIn('omlx_model_loaded{model="odd\\"name"} 1', lines)
        self.assertEqual(lines.count("# TYPE omlx_model_loaded gauge"), 1)

    def test_with_no_model_loaded_none_is_named(self):
        text = omlx_stats.render(HEALTH, dict(STATUS, loaded_models=[]), None)
        self.assertNotIn("omlx_model_loaded", text)

    def test_without_the_status_page_the_live_numbers_are_left_out(self):
        text = omlx_stats.render(HEALTH, None, None)
        self.assertNotIn("omlx_requests_active", text)
        self.assertNotIn("omlx_info", text)

    def test_a_healthy_server_reports_up_and_its_memory(self):
        lines = omlx_stats.render(HEALTH, None, None).splitlines()
        self.assertIn("omlx_up 1", lines)
        self.assertIn("omlx_models 5", lines)
        self.assertIn("omlx_models_loaded 1", lines)
        self.assertIn("omlx_model_memory_bytes 23535950307", lines)
        self.assertIn("omlx_memory_ceiling_bytes 47590157460", lines)

    def test_a_server_that_does_not_answer_reports_down(self):
        lines = omlx_stats.render(None, None, None).splitlines()
        self.assertIn("omlx_up 0", lines)
        self.assertFalse([line for line in lines if line.startswith("omlx_models")])

    def test_a_server_still_loading_reports_down(self):
        lines = omlx_stats.render({"status": "loading"}, None, None).splitlines()
        self.assertIn("omlx_up 0", lines)

    def test_saved_totals_are_reported_for_each_model(self):
        lines = omlx_stats.render(None, None, STATS).splitlines()
        self.assertIn('omlx_requests_total{model="Qwen-8bit"} 12', lines)
        self.assertIn('omlx_prompt_tokens_total{model="Qwen-8bit"} 1000', lines)
        self.assertIn('omlx_completion_tokens_total{model="Qwen-8bit"} 200', lines)
        self.assertIn('omlx_cached_tokens_total{model="Qwen-8bit"} 300', lines)
        self.assertIn('omlx_prefill_seconds_total{model="Qwen-8bit"} 1.5', lines)
        self.assertIn('omlx_generation_seconds_total{model="Qwen-8bit"} 20.25', lines)

    def test_each_metric_is_typed_once(self):
        stats = {"per_model": {"a": STATS["per_model"]["Qwen-8bit"], "b": {"requests": 1}}}
        lines = omlx_stats.render(HEALTH, None, stats).splitlines()
        types = [line for line in lines if line.startswith("# TYPE omlx_requests_total")]
        self.assertEqual(types, ["# TYPE omlx_requests_total counter"])
        self.assertIn('omlx_requests_total{model="b"} 1', lines)

    def test_a_model_name_with_quotes_is_escaped(self):
        stats = {"per_model": {'odd"name\\x': {"requests": 1}}}
        lines = omlx_stats.render(None, None, stats).splitlines()
        self.assertIn('omlx_requests_total{model="odd\\"name\\\\x"} 1', lines)


class ReadAndWriteTest(unittest.TestCase):
    def test_a_missing_or_broken_stats_file_reads_as_nothing(self):
        with tempfile.TemporaryDirectory() as folder:
            self.assertIsNone(omlx_stats.read_stats(os.path.join(folder, "none.json")))
            broken = os.path.join(folder, "broken.json")
            with open(broken, "w") as handle:
                handle.write("{not json")
            self.assertIsNone(omlx_stats.read_stats(broken))

    def test_a_stats_file_is_read(self):
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "stats.json")
            with open(path, "w") as handle:
                json.dump(STATS, handle)
            self.assertEqual(omlx_stats.read_stats(path), STATS)

    def test_a_server_that_is_not_there_reads_as_nothing(self):
        # Port 9 on this machine: nothing listens there.
        self.assertIsNone(omlx_stats.read_health("http://127.0.0.1:9"))

    def test_the_key_is_read_from_its_file_without_the_line_end(self):
        with tempfile.TemporaryDirectory() as folder:
            self.assertIsNone(omlx_stats.read_key(os.path.join(folder, "none")))
            path = os.path.join(folder, "key")
            with open(path, "w") as handle:
                handle.write("good\n")
            self.assertEqual(omlx_stats.read_key(path), "good")

    def test_the_status_page_is_read_with_the_key(self):
        server = http.server.HTTPServer(("127.0.0.1", 0), Page)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        url = "http://127.0.0.1:%d" % server.server_port
        try:
            self.assertEqual(omlx_stats.read_status(url, "good"), STATUS)
            with warnings.catch_warnings(record=True) as caught:
                warnings.simplefilter("always", ResourceWarning)
                self.assertIsNone(omlx_stats.read_status(url, "wrong"))
                gc.collect()
            self.assertEqual([str(w.message) for w in caught], [])
            self.assertIsNone(omlx_stats.read_status(url, None))
        finally:
            server.shutdown()
            server.server_close()

    def test_the_file_is_written_whole_and_leaves_nothing_else(self):
        with tempfile.TemporaryDirectory() as folder:
            target = os.path.join(folder, "new", "omlx.prom")
            omlx_stats.write(target, "omlx_up 1\n")
            omlx_stats.write(target, "omlx_up 0\n")
            with open(target) as handle:
                self.assertEqual(handle.read(), "omlx_up 0\n")
            self.assertEqual(os.listdir(os.path.dirname(target)), ["omlx.prom"])


if __name__ == "__main__":
    unittest.main()
