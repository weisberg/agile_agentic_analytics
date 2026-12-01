"""End-to-end native binary checks using Python's standard library only."""

import json
import os
from pathlib import Path
import shutil
import socket
import stat
import subprocess
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[1]


class BridgeTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="deck-")
        self.home = Path(self.temp.name) / "state"
        self.env = {**os.environ, "STREAM_DECK_HOME": str(self.home)}
        self.exe = ROOT / "bin/stream-deck"
        self.proc = subprocess.Popen(
            [self.exe, "serve", "--simulate", "--permissions"],
            env=self.env,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
        for _ in range(100):
            if (self.home / "bridge.sock").exists():
                break
            if self.proc.poll() is not None:
                self.fail(self.proc.communicate())
            time.sleep(0.02)
        self.rpc({"op": "status"})

    def tearDown(self):
        self.proc.terminate()
        self.proc.communicate(timeout=5)
        self.temp.cleanup()

    def rpc(self, message):
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
            client.settimeout(4)
            client.connect(str(self.home / "bridge.sock"))
            client.sendall(json.dumps(message).encode() + b"\n")
            with client.makefile("rb") as f:
                result = json.loads(f.readline())
        return result

    def session(self, sid="a", mod=True):
        reply = self.rpc(
            {
                "op": "exchange",
                "session_id": sid,
                "mod": mod,
                "cwd": "/tmp/project " + sid,
                "usage": {"context": 65, "cost": 1.2},
            }
        )
        self.wait_frame()
        return reply

    def wait_frame(self):
        for _ in range(100):
            status = self.rpc({"op": "status"})
            if status["display_current"]:
                return status
            time.sleep(0.02)
        self.fail("Control frame did not finish displaying")

    def key(self, index, down):
        report = [1, 0, 8, 0] + [int(i == index and down) for i in range(8)]
        return self.rpc({"op": "input", "report": report})

    def permission(self, sid="a"):
        reply = self.rpc({"op": "permission", "session_id": sid, "tool": "Bash", "summary": '{"command":"git status"}'})
        if reply.get("id"):
            for _ in range(100):
                status = self.rpc({"op": "status"})
                if status["displayed_request"] == reply["id"] and status["permission_armed"]:
                    break
                time.sleep(0.02)
            else:
                self.fail("Permission frame was not displayed and armed")
        return reply

    def test_session_targeting_edges_and_existing_draft_contract(self):
        self.session("a")
        self.session("b")
        self.key(4, True)
        self.key(4, True)  # A held key must not repeat.
        self.key(4, False)
        self.assertEqual(self.session("b")["actions"], [])
        ready = self.session("a")["actions"]
        self.assertEqual(len(ready), 1)
        self.assertEqual(ready[0]["session_id"], "a")
        self.assertEqual(ready[0]["kind"], "fill")
        self.assertIn("implementation plan", ready[0]["text"])
        self.assertEqual(self.session("a")["actions"], [])

    def test_classic_session_cannot_receive_controls(self):
        self.session(mod=False)
        self.key(4, True)
        self.key(4, False)
        self.assertEqual(self.session(mod=False)["actions"], [])

    def test_hold_to_approve_is_request_bound_and_consumed_once(self):
        self.session()
        rid = self.permission()["id"]
        self.key(0, True)
        self.key(0, False)
        self.assertEqual(self.rpc({"op": "decision", "id": rid})["result"], "pending")
        self.key(0, True)
        time.sleep(0.75)
        self.key(0, False)
        self.assertEqual(self.rpc({"op": "decision", "id": rid})["result"], "allow")
        self.assertEqual(self.rpc({"op": "decision", "id": rid})["result"], "defer")

    def test_changing_sessions_during_hold_cannot_approve(self):
        self.session("a")
        self.session("b")
        rid = self.permission("a")["id"]
        self.key(0, True)
        time.sleep(0.72)
        self.rpc({"op": "select", "session_id": "b"})
        self.key(0, False)
        self.assertEqual(self.rpc({"op": "decision", "id": rid})["result"], "pending")

    def test_permission_timeout_falls_back(self):
        self.session()
        rid = self.permission()["id"]
        time.sleep(25.1)
        self.assertEqual(self.rpc({"op": "decision", "id": rid})["result"], "defer")

    def test_long_permission_and_duplicate_request_defer(self):
        self.session()
        self.assertEqual(
            self.rpc({"op": "permission", "session_id": "a", "tool": "Bash", "summary": "x" * 241})["result"], "defer"
        )
        self.permission()
        self.assertEqual(self.permission()["result"], "defer")

    def test_hook_permission_output_and_no_raw_payload_retention(self):
        event = {
            "hook_event_name": "PermissionRequest",
            "session_id": "a",
            "cwd": "/tmp/test",
            "tool_name": "Bash",
            "tool_input": {"command": "git status"},
            "transcript_path": "private",
        }
        child = subprocess.Popen([self.exe, "hook"], env=self.env, stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        child.stdin.write(json.dumps(event).encode())
        child.stdin.close()
        for _ in range(100):
            if self.rpc({"op": "status"}).get("permission_armed"):
                break
            time.sleep(0.02)
        self.key(1, True)
        self.key(1, False)
        response = json.loads(child.stdout.read())
        child.wait(timeout=3)
        child.stdout.close()
        self.assertEqual(response["hookSpecificOutput"]["decision"]["behavior"], "deny")
        self.assertNotIn("private", json.dumps(self.rpc({"op": "status"})))

    def test_successful_tool_hook_clears_waiting_status(self):
        self.session()
        self.rpc({"op": "event", "session_id": "a", "event": "PermissionRequest"})
        hooks = json.loads((ROOT / "hooks/hooks.json").read_text())["hooks"]
        command = hooks["PostToolUse"][0]["hooks"][0]["command"]
        output = subprocess.check_output(
            ["/bin/sh", "-c", command],
            env={**self.env, "CLAUDE_PLUGIN_ROOT": str(ROOT)},
            input=json.dumps({"hook_event_name": "PostToolUse", "session_id": "a"}).encode(),
        )
        self.assertEqual(json.loads(output), {})
        self.assertEqual(self.rpc({"op": "status"})["sessions"][0]["status"], "working")

    def test_session_end_cancels_pending_and_actions(self):
        self.session()
        rid = self.permission()["id"]
        self.rpc({"op": "event", "event": "SessionEnd", "session_id": "a"})
        self.assertEqual(self.rpc({"op": "decision", "id": rid})["result"], "defer")
        self.assertEqual(self.rpc({"op": "status"})["sessions"], [])

    def test_dials_touch_and_invalid_reports(self):
        self.session("a")
        self.session("b")
        status = self.rpc({"op": "input", "report": [1, 3, 0, 0, 1, 1, 0, 0, 0]})
        self.assertEqual(status["selected"], "b")
        status = self.rpc({"op": "input", "report": [1, 2, 0, 0, 1, 0, 0xFF, 2, 1, 0]})
        self.assertEqual(status["page"], "Challenge")
        self.assertTrue(self.rpc({"op": "input", "report": [1]})["ok"])
        self.assertFalse(self.rpc({"op": "input", "report": ["bad"]})["ok"])
        self.assertFalse(self.rpc({"op": "nonsense"})["ok"])

    def test_hook_offline_is_fast_and_empty(self):
        env = {**self.env, "STREAM_DECK_HOME": str(Path(self.temp.name) / "offline")}
        before = time.monotonic()
        out = subprocess.check_output(
            [self.exe, "hook"], input=b'{"session_id":"a","hook_event_name":"PermissionRequest"}', env=env
        )
        self.assertEqual(json.loads(out), {})
        self.assertLess(time.monotonic() - before, 1)

    def test_invalid_native_flags_do_not_start_another_bridge(self):
        env = {**self.env, "STREAM_DECK_HOME": str(Path(self.temp.name) / "bad-flags")}
        result = subprocess.run([self.exe, "start", "--simulat"], env=env, capture_output=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((Path(env["STREAM_DECK_HOME"]) / "bridge.sock").exists())

    def test_stop_queue_binds_the_heartbeat_turn(self):
        self.rpc({"op": "exchange", "session_id": "a", "mod": True, "turn_id": "old-turn"})
        self.wait_frame()
        self.key(3, True)
        self.key(3, False)
        reply = self.rpc({"op": "exchange", "session_id": "a", "mod": True, "turn_id": "new-turn"})
        self.assertEqual(reply["actions"][0]["turn_id"], "old-turn")

    def test_untrusted_state_directory_rejected(self):
        self.assertEqual(stat.S_IMODE(self.home.stat().st_mode), 0o700)
        target = Path(self.temp.name) / "link"
        target.symlink_to(self.home, target_is_directory=True)
        result = subprocess.run(
            [self.exe, "serve", "--simulate"], env={**self.env, "STREAM_DECK_HOME": str(target)}, capture_output=True
        )
        self.assertNotEqual(result.returncode, 0)

    def test_hooks_and_mod_clients_ignore_different_plugin_private_data(self):
        # Claude injects CLAUDE_PLUGIN_DATA into classic hooks, but not Mod
        # process.run. Both must address the same per-user USB broker.
        hook_env = {**self.env, "CLAUDE_PLUGIN_DATA": "/tmp/hook-private-data"}
        mod_env = {k: v for k, v in self.env.items() if k != "CLAUDE_PLUGIN_DATA"}
        hook_status = json.loads(subprocess.check_output([self.exe, "status"], env=hook_env))
        mod_status = json.loads(subprocess.check_output([self.exe, "status"], env=mod_env))
        self.assertEqual(hook_status["model"], mod_status["model"])
        self.assertTrue(hook_status["simulation"])

    def test_cached_plugin_without_source_workspace(self):
        cache = Path(self.temp.name) / "plugin cache with spaces"
        shutil.copytree(ROOT, cache)
        env = {**self.env, "STREAM_DECK_HOME": str(Path(self.temp.name) / "cache-state"), "PATH": "/usr/bin:/bin"}
        binary = cache / "bin/stream-deck"
        sandbox = ["/usr/bin/sandbox-exec", "-p", '(version 1)(allow default)(deny network-outbound (remote ip "*:*"))']
        try:
            result = json.loads(subprocess.check_output([*sandbox, binary, "start", "--simulate"], env=env))
            self.assertTrue(result["simulation"])
            self.assertFalse(result["connected"])
        finally:
            subprocess.run([binary, "stop"], env=env, capture_output=True)


if __name__ == "__main__":
    unittest.main(verbosity=2)
