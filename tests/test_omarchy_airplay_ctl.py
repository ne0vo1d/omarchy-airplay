import fcntl
import io
import json
import os
import runpy
import stat
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import MagicMock, patch


ROOT = Path(__file__).parents[1]
CTL = runpy.run_path(ROOT / "bin" / "omarchy-airplay-ctl")
RUN = runpy.run_path(ROOT / "bin" / "omarchy-airplay-run")
unescape = CTL["unescape"]
main = CTL["main"]
read = CTL["read"]
dfd = CTL["dfd"]
Streamer = RUN["Streamer"]
LINE_MAX = RUN["LINE_MAX"]


def _monitor(mid=42, name="AIRPLAY-a1b2c3d4", serial="ser-1", description="Headless"):
    return {
        "id": mid,
        "name": name,
        "serial": serial,
        "description": description,
        "width": 3840,
        "height": 2160,
        "refreshRate": 60,
        "scale": 2,
    }


def _legacy_monitor(mid=7):
    return _monitor(mid=mid, name="AIRPLAY", description="Headless AIRPLAY")


def _ctl_globals():
    # runpy.run_path returns a copy; live function globals are the real module dict.
    return CTL["virtual_display"].__globals__


def _patch_run_cmd(fake):
    g = _ctl_globals()
    previous = g["run_cmd"]
    g["run_cmd"] = fake
    CTL["run_cmd"] = fake
    return previous


def _restore_run_cmd(previous):
    g = _ctl_globals()
    g["run_cmd"] = previous
    CTL["run_cmd"] = previous


class UnescapeTest(unittest.TestCase):
    def test_decodes_utf8_octets(self):
        self.assertEqual(unescape(r"B\195\188ro"), "Büro")

    def test_decodes_ascii_escape(self):
        self.assertEqual(unescape(r"Living\032Room"), "Living Room")

    def test_preserves_unescaped_unicode(self):
        self.assertEqual(unescape("日本語"), "日本語")

    def test_handles_single_char_escapes(self):
        self.assertEqual(unescape(r"A\.B\\C"), r"A.B\C")

    def test_out_of_range_escape_left_alone(self):
        self.assertEqual(unescape(r"Room\999"), r"Room\999")


class MissingCredentialsTest(unittest.TestCase):
    def test_clear_restore_before_first_pairing_is_a_noop(self):
        with tempfile.TemporaryDirectory() as config_home:
            with patch.dict(os.environ, {"XDG_CONFIG_HOME": config_home}):
                with patch.object(sys, "argv", ["omarchy-airplay-ctl", "clear-restore", "AA:BB"]):
                    self.assertIsNone(main())


class DiscoverPortTest(unittest.TestCase):
    def test_save_accepts_optional_port(self):
        with tempfile.TemporaryDirectory() as config_home:
            with patch.dict(os.environ, {"XDG_CONFIG_HOME": config_home}):
                with patch.object(sys, "argv", ["omarchy-airplay-ctl", "save", "TV", "192.0.2.10", "AA:BB:CC:DD:EE:FF", "54263"]):
                    self.assertIsNone(main())
                target = Path(config_home) / "omarchy-airplay" / "target.tsv"
                self.assertEqual(target.read_text(), "TV\t192.0.2.10\tAA:BB:CC:DD:EE:FF\t54263\n")
                self.assertEqual(stat.S_IMODE(target.stat().st_mode), 0o600)


class CredentialReadTest(unittest.TestCase):
    def test_refuses_group_or_other_readable_credentials(self):
        with tempfile.TemporaryDirectory() as config_home:
            dt = Path(config_home) / "doubletake"
            dt.mkdir(mode=0o700)
            creds = dt / "credentials.json"
            creds.write_text("{}")
            creds.chmod(0o644)
            with patch.dict(os.environ, {"XDG_CONFIG_HOME": config_home}):
                d = dfd("doubletake")
                try:
                    with self.assertRaises(SystemExit) as raised:
                        read(d, "credentials.json", 1048576)
                    self.assertEqual(raised.exception.code, 2)
                finally:
                    os.close(d)

    def test_accepts_private_credentials(self):
        with tempfile.TemporaryDirectory() as config_home:
            dt = Path(config_home) / "doubletake"
            dt.mkdir(mode=0o700)
            creds = dt / "credentials.json"
            creds.write_text('{"AA:BB":{}}')
            creds.chmod(0o600)
            with patch.dict(os.environ, {"XDG_CONFIG_HOME": config_home}):
                d = dfd("doubletake")
                try:
                    self.assertEqual(read(d, "credentials.json", 1048576), b'{"AA:BB":{}}')
                finally:
                    os.close(d)


class VirtualOwnershipTest(unittest.TestCase):
    def test_virtual_name_format(self):
        self.assertTrue(CTL["virtual_name_ok"]("AIRPLAY-deadbeef"))
        self.assertFalse(CTL["virtual_name_ok"]("AIRPLAY"))
        self.assertFalse(CTL["virtual_name_ok"]("AIRPLAY-DEADBEEF"))
        self.assertFalse(CTL["virtual_name_ok"]("AIRPLAY-abcd"))
        self.assertFalse(CTL["virtual_name_ok"]("HEADLESS-1"))
        self.assertRegex(CTL["new_virtual_name"](), r"^AIRPLAY-[0-9a-f]{8}$")

    def test_marker_roundtrip_records_session_and_unique_name(self):
        mon = _monitor()
        with tempfile.TemporaryDirectory() as runtime:
            env = {"XDG_RUNTIME_DIR": runtime, "HYPRLAND_INSTANCE_SIGNATURE": "sig-abc"}
            with patch.dict(os.environ, env, clear=False):
                self.assertFalse(CTL["virtual_marker_owned"](mon))
                CTL["virtual_marker_write"](mon)
                self.assertTrue(CTL["virtual_marker_owned"](mon))
                marker = Path(runtime) / "omarchy-airplay" / "virtual-output"
                data = json.loads(marker.read_text())
                self.assertEqual(data["name"], "AIRPLAY-a1b2c3d4")
                self.assertEqual(data["signature"], "sig-abc")
                self.assertEqual(data["id"], 42)
                self.assertNotIn("serial", data)
                self.assertEqual(stat.S_IMODE(marker.stat().st_mode), 0o600)
                CTL["virtual_marker_clear"]()
                self.assertFalse(CTL["virtual_marker_owned"](mon))

    def test_refuses_to_claim_without_hyprland_signature(self):
        with tempfile.TemporaryDirectory() as runtime:
            env = {"XDG_RUNTIME_DIR": runtime}
            with patch.dict(os.environ, env, clear=False):
                os.environ.pop("HYPRLAND_INSTANCE_SIGNATURE", None)
                with self.assertRaises(SystemExit) as raised:
                    CTL["virtual_marker_write"](_monitor())
                self.assertEqual(raised.exception.code, 1)

    def test_refuses_legacy_fixed_name_in_marker_write(self):
        with tempfile.TemporaryDirectory() as runtime:
            with patch.dict(os.environ, {"XDG_RUNTIME_DIR": runtime, "HYPRLAND_INSTANCE_SIGNATURE": "sig-abc"}, clear=False):
                with self.assertRaises(SystemExit) as raised:
                    CTL["virtual_marker_write"](_legacy_monitor())
                self.assertEqual(raised.exception.code, 1)

    def test_stale_marker_after_compositor_restart(self):
        mon = _monitor()
        with tempfile.TemporaryDirectory() as runtime:
            with patch.dict(os.environ, {"XDG_RUNTIME_DIR": runtime, "HYPRLAND_INSTANCE_SIGNATURE": "old-sig"}, clear=False):
                CTL["virtual_marker_write"](mon)
            with patch.dict(os.environ, {"XDG_RUNTIME_DIR": runtime, "HYPRLAND_INSTANCE_SIGNATURE": "new-sig"}, clear=False):
                self.assertFalse(CTL["virtual_marker_owned"](mon))
                marker = Path(runtime) / "omarchy-airplay" / "virtual-output"
                self.assertFalse(marker.exists())

    def test_id_reuse_same_unique_name_still_owned(self):
        # Hyprland reuses the monitor ID for the same name once free. Ownership
        # is the unique name + signature, so a reused id does not matter.
        original = _monitor(mid=5, name="AIRPLAY-aabbccdd")
        reused = _monitor(mid=5, name="AIRPLAY-aabbccdd", serial="other")
        with tempfile.TemporaryDirectory() as runtime:
            with patch.dict(os.environ, {"XDG_RUNTIME_DIR": runtime, "HYPRLAND_INSTANCE_SIGNATURE": "sig-abc"}, clear=False):
                CTL["virtual_marker_write"](original)
                self.assertTrue(CTL["virtual_marker_owned"](reused))

    def test_different_unique_name_is_unowned(self):
        original = _monitor(mid=5, name="AIRPLAY-aabbccdd")
        other = _monitor(mid=5, name="AIRPLAY-11223344")
        with tempfile.TemporaryDirectory() as runtime:
            with patch.dict(os.environ, {"XDG_RUNTIME_DIR": runtime, "HYPRLAND_INSTANCE_SIGNATURE": "sig-abc"}, clear=False):
                CTL["virtual_marker_write"](original)
                self.assertFalse(CTL["virtual_marker_owned"](other))
                marker = Path(runtime) / "omarchy-airplay" / "virtual-output"
                self.assertFalse(marker.exists())

    def test_legacy_name_only_marker_is_stale(self):
        mon = _monitor()
        with tempfile.TemporaryDirectory() as runtime:
            state = Path(runtime) / "omarchy-airplay"
            state.mkdir(mode=0o700)
            marker = state / "virtual-output"
            marker.write_text("AIRPLAY\n")
            marker.chmod(0o600)
            with patch.dict(os.environ, {"XDG_RUNTIME_DIR": runtime, "HYPRLAND_INSTANCE_SIGNATURE": "sig-abc"}, clear=False):
                self.assertFalse(CTL["virtual_marker_owned"](mon))
                self.assertFalse(marker.exists())

    def test_legacy_fixed_name_json_marker_is_stale(self):
        mon = _legacy_monitor()
        with tempfile.TemporaryDirectory() as runtime:
            state = Path(runtime) / "omarchy-airplay"
            state.mkdir(mode=0o700)
            marker = state / "virtual-output"
            marker.write_text(json.dumps({"name": "AIRPLAY", "signature": "sig-abc", "id": 7}))
            marker.chmod(0o600)
            with patch.dict(os.environ, {"XDG_RUNTIME_DIR": runtime, "HYPRLAND_INSTANCE_SIGNATURE": "sig-abc"}, clear=False):
                self.assertFalse(CTL["virtual_marker_owned"](mon))
                self.assertFalse(marker.exists())

    def test_virtual_off_leaves_legacy_airplay_untouched(self):
        legacy = _legacy_monitor()
        with tempfile.TemporaryDirectory() as runtime:
            with patch.dict(os.environ, {"XDG_RUNTIME_DIR": runtime, "HYPRLAND_INSTANCE_SIGNATURE": "sig-abc"}, clear=False):
                commands = []

                def fake_run_cmd(cmd, timeout=4, limit=CTL["HYPR_OUT_MAX"]):
                    commands.append(list(cmd))
                    if cmd[:3] == ["hyprctl", "-j", "monitors"]:
                        return 0, json.dumps([legacy]).encode(), b""
                    return 0, b"ok", b""

                prev = _patch_run_cmd(fake_run_cmd)
                try:
                    with patch.object(sys, "argv", ["omarchy-airplay-ctl", "virtual-off"]):
                        with patch("sys.stderr", new_callable=io.StringIO) as err:
                            self.assertIsNone(main())
                            self.assertIn("hyprctl output remove AIRPLAY", err.getvalue())
                    self.assertFalse(any(c[:3] == ["hyprctl", "output", "remove"] for c in commands))
                finally:
                    _restore_run_cmd(prev)

    def test_virtual_off_refuses_stale_marker_after_restart(self):
        mon = _monitor()
        with tempfile.TemporaryDirectory() as runtime:
            with patch.dict(os.environ, {"XDG_RUNTIME_DIR": runtime, "HYPRLAND_INSTANCE_SIGNATURE": "old-sig"}, clear=False):
                CTL["virtual_marker_write"](mon)
            with patch.dict(os.environ, {"XDG_RUNTIME_DIR": runtime, "HYPRLAND_INSTANCE_SIGNATURE": "new-sig"}, clear=False):
                commands = []

                def fake_run_cmd(cmd, timeout=4, limit=CTL["HYPR_OUT_MAX"]):
                    commands.append(list(cmd))
                    return 0, json.dumps([mon]).encode(), b""

                prev = _patch_run_cmd(fake_run_cmd)
                try:
                    with patch.object(sys, "argv", ["omarchy-airplay-ctl", "virtual-off"]):
                        self.assertIsNone(main())
                    self.assertFalse(any(c[:3] == ["hyprctl", "output", "remove"] for c in commands))
                finally:
                    _restore_run_cmd(prev)

    def test_virtual_off_removes_owned_unique_output(self):
        mon = _monitor(name="AIRPLAY-feedface")
        with tempfile.TemporaryDirectory() as runtime:
            with patch.dict(os.environ, {"XDG_RUNTIME_DIR": runtime, "HYPRLAND_INSTANCE_SIGNATURE": "sig-abc"}, clear=False):
                CTL["virtual_marker_write"](mon)
                commands = []

                def fake_run_cmd(cmd, timeout=4, limit=CTL["HYPR_OUT_MAX"]):
                    commands.append(list(cmd))
                    if cmd[:3] == ["hyprctl", "-j", "monitors"]:
                        return 0, json.dumps([mon]).encode(), b""
                    return 0, b"ok", b""

                prev = _patch_run_cmd(fake_run_cmd)
                try:
                    with patch.object(sys, "argv", ["omarchy-airplay-ctl", "virtual-off"]):
                        self.assertIsNone(main())
                    self.assertIn(["hyprctl", "output", "remove", "AIRPLAY-feedface"], commands)
                    self.assertNotIn(["hyprctl", "output", "remove", "AIRPLAY"], commands)
                finally:
                    _restore_run_cmd(prev)
                marker = Path(runtime) / "omarchy-airplay" / "virtual-output"
                self.assertFalse(marker.exists())

    def test_virtual_on_claims_marker_before_create(self):
        legacy = _legacy_monitor(mid=1)
        with tempfile.TemporaryDirectory() as runtime:
            with patch.dict(os.environ, {"XDG_RUNTIME_DIR": runtime, "HYPRLAND_INSTANCE_SIGNATURE": "sig-abc"}, clear=False):
                created_name = {"value": None}
                commands = []
                marker_before_create = {"seen": False}

                def fake_run_cmd(cmd, timeout=4, limit=CTL["HYPR_OUT_MAX"]):
                    commands.append(list(cmd))
                    if cmd[:3] == ["hyprctl", "output", "create"]:
                        created_name["value"] = cmd[4]
                        marker = Path(runtime) / "omarchy-airplay" / "virtual-output"
                        marker_before_create["seen"] = marker.is_file()
                        if marker.is_file():
                            data = json.loads(marker.read_text())
                            self.assertEqual(data["name"], cmd[4])
                            self.assertEqual(data["signature"], "sig-abc")
                            self.assertNotIn("id", data)
                        return 0, b"ok", b""
                    if cmd[:3] == ["hyprctl", "-j", "monitors"]:
                        mons = [legacy]
                        if created_name["value"]:
                            mons.append(_monitor(mid=9, name=created_name["value"]))
                        return 0, json.dumps(mons).encode(), b""
                    return 0, b"ok", b""

                prev = _patch_run_cmd(fake_run_cmd)
                try:
                    with patch("time.sleep"):
                        with patch("sys.stderr", new_callable=io.StringIO):
                            with patch.object(sys, "argv", ["omarchy-airplay-ctl", "virtual-on", "3840x2160@60", "2"]):
                                self.assertIsNone(main())
                finally:
                    _restore_run_cmd(prev)
                self.assertTrue(marker_before_create["seen"])
                self.assertTrue(CTL["virtual_name_ok"](created_name["value"]))
                create_calls = [c for c in commands if c[:3] == ["hyprctl", "output", "create"]]
                self.assertEqual(create_calls, [["hyprctl", "output", "create", "headless", created_name["value"]]])
                self.assertFalse(any(c[:3] == ["hyprctl", "output", "remove"] for c in commands))
                eval_calls = [c for c in commands if c[:2] == ["hyprctl", "eval"]]
                self.assertEqual(len(eval_calls), 1)
                self.assertIn(f'output = "{created_name["value"]}"', eval_calls[0][2])
                marker = Path(runtime) / "omarchy-airplay" / "virtual-output"
                data = json.loads(marker.read_text())
                self.assertEqual(data["name"], created_name["value"])
                self.assertEqual(data["signature"], "sig-abc")
                self.assertEqual(data["id"], 9)
                lock = Path(runtime) / "omarchy-airplay" / ".virtual-output.lock"
                self.assertTrue(lock.is_file())
                self.assertEqual(stat.S_IMODE(lock.stat().st_mode), 0o600)

    def test_virtual_on_reconfigures_owned_unique_output(self):
        mon = _monitor(name="AIRPLAY-0badf00d")
        with tempfile.TemporaryDirectory() as runtime:
            with patch.dict(os.environ, {"XDG_RUNTIME_DIR": runtime, "HYPRLAND_INSTANCE_SIGNATURE": "sig-abc"}, clear=False):
                CTL["virtual_marker_write"](mon)
                commands = []

                def fake_run_cmd(cmd, timeout=4, limit=CTL["HYPR_OUT_MAX"]):
                    commands.append(list(cmd))
                    if cmd[:3] == ["hyprctl", "-j", "monitors"]:
                        return 0, json.dumps([mon]).encode(), b""
                    return 0, b"ok", b""

                prev = _patch_run_cmd(fake_run_cmd)
                try:
                    with patch("time.sleep"):
                        with patch.object(sys, "argv", ["omarchy-airplay-ctl", "virtual-on", "2560x1440@60", "1.5"]):
                            self.assertIsNone(main())
                finally:
                    _restore_run_cmd(prev)
                self.assertFalse(any(c[:3] == ["hyprctl", "output", "create"] for c in commands))
                eval_calls = [c for c in commands if c[:2] == ["hyprctl", "eval"]]
                self.assertEqual(len(eval_calls), 1)
                self.assertIn('output = "AIRPLAY-0badf00d"', eval_calls[0][2])
                self.assertIn('mode = "2560x1440@60"', eval_calls[0][2])

    def test_virtual_on_removes_orphan_when_create_never_appears(self):
        with tempfile.TemporaryDirectory() as runtime:
            with patch.dict(os.environ, {"XDG_RUNTIME_DIR": runtime, "HYPRLAND_INSTANCE_SIGNATURE": "sig-abc"}, clear=False):
                created_name = {"value": None}
                commands = []

                def fake_run_cmd(cmd, timeout=4, limit=CTL["HYPR_OUT_MAX"]):
                    commands.append(list(cmd))
                    if cmd[:3] == ["hyprctl", "output", "create"]:
                        created_name["value"] = cmd[4]
                        return 0, b"ok", b""
                    if cmd[:3] == ["hyprctl", "-j", "monitors"]:
                        return 0, b"[]", b""
                    if cmd[:3] == ["hyprctl", "output", "remove"]:
                        return 0, b"ok", b""
                    return 0, b"ok", b""

                prev = _patch_run_cmd(fake_run_cmd)
                try:
                    with patch("time.sleep"):
                        with patch.object(sys, "argv", ["omarchy-airplay-ctl", "virtual-on", "3840x2160@60", "2"]):
                            with self.assertRaises(SystemExit) as raised:
                                main()
                            self.assertEqual(raised.exception.code, 1)
                finally:
                    _restore_run_cmd(prev)
                self.assertTrue(CTL["virtual_name_ok"](created_name["value"]))
                self.assertIn(["hyprctl", "output", "remove", created_name["value"]], commands)
                marker = Path(runtime) / "omarchy-airplay" / "virtual-output"
                self.assertFalse(marker.exists())

    def test_invalid_hyprland_signature_rejected(self):
        with tempfile.TemporaryDirectory() as runtime:
            with patch.dict(os.environ, {"XDG_RUNTIME_DIR": runtime, "HYPRLAND_INSTANCE_SIGNATURE": "../evil"}, clear=False):
                self.assertEqual(CTL["hyprland_signature"](), "")
                with self.assertRaises(SystemExit):
                    CTL["virtual_marker_write"](_monitor())

    def test_virtual_monitors_none_when_run_cmd_fails(self):
        prev = _patch_run_cmd(lambda *args, **kwargs: None)
        try:
            self.assertIsNone(CTL["virtual_monitors"]())
        finally:
            _restore_run_cmd(prev)

    def test_refuses_group_readable_runtime_dir(self):
        with tempfile.TemporaryDirectory() as runtime:
            os.chmod(runtime, 0o755)
            with patch.dict(os.environ, {"XDG_RUNTIME_DIR": runtime, "HYPRLAND_INSTANCE_SIGNATURE": "sig-abc"}, clear=False):
                with self.assertRaises(SystemExit) as raised:
                    CTL["rdfd"](True)
                self.assertEqual(raised.exception.code, 2)

    def test_firewall_load_rejects_corrupt_row(self):
        with tempfile.TemporaryDirectory() as config_home:
            state = Path(config_home) / "omarchy-airplay"
            state.mkdir(mode=0o700)
            row = state / "firewall.tsv"
            row.write_text("AA:BB\tnot-an-ip\t60000-60010\n")
            row.chmod(0o600)
            with patch.dict(os.environ, {"XDG_CONFIG_HOME": config_home}):
                with patch.object(sys, "argv", ["omarchy-airplay-ctl", "firewall-load", "AA:BB"]):
                    with self.assertRaises(SystemExit) as raised:
                        main()
                    self.assertEqual(raised.exception.code, 2)


class StreamLineBoundTest(unittest.TestCase):
    def test_caps_unterminated_line(self):
        chunks = []

        class Out:
            class buffer:
                @staticmethod
                def write(data):
                    chunks.append(bytes(data))

                @staticmethod
                def flush():
                    pass

        s = Streamer(Out)
        s.feed(b"x" * (LINE_MAX + 100))
        joined = b"".join(chunks)
        self.assertIn(b"\n", joined)
        self.assertLessEqual(max((len(p) for p in joined.split(b"\n") if p), default=0), LINE_MAX)
        self.assertLessEqual(s.linelen, LINE_MAX)


class RunnerTimeoutTest(unittest.TestCase):
    def test_rejects_out_of_range_timeout(self):
        with patch.object(sys, "argv", ["omarchy-airplay-run", "--timeout", "9999", "--", "true"]):
            with self.assertRaises(SystemExit) as raised:
                RUN["main"]()
            self.assertEqual(raised.exception.code, 2)


class CredentialsLockTest(unittest.TestCase):
    def test_forget_locks_and_writes_atomically(self):
        with tempfile.TemporaryDirectory() as config_home:
            dt = Path(config_home) / "doubletake"
            dt.mkdir(mode=0o700)
            creds = dt / "credentials.json"
            creds.write_text('{"AA:BB":{"restore_token":"t"},"CC:DD":{}}')
            creds.chmod(0o600)
            with patch.dict(os.environ, {"XDG_CONFIG_HOME": config_home}):
                with patch.object(sys, "argv", ["omarchy-airplay-ctl", "forget", "AA:BB"]):
                    self.assertIsNone(main())
            data = json.loads(creds.read_text())
            self.assertNotIn("AA:BB", data)
            self.assertIn("CC:DD", data)
            self.assertEqual(stat.S_IMODE(creds.stat().st_mode), 0o600)
            lock = dt / ".credentials.lock"
            self.assertTrue(lock.is_file())
            self.assertEqual(stat.S_IMODE(lock.stat().st_mode), 0o600)

    def test_clear_restore_under_lock(self):
        with tempfile.TemporaryDirectory() as config_home:
            dt = Path(config_home) / "doubletake"
            dt.mkdir(mode=0o700)
            creds = dt / "credentials.json"
            creds.write_text('{"AA:BB":{"restore_token":"secret","keep":1}}')
            creds.chmod(0o600)
            with patch.dict(os.environ, {"XDG_CONFIG_HOME": config_home}):
                with patch.object(sys, "argv", ["omarchy-airplay-ctl", "clear-restore", "AA:BB"]):
                    self.assertIsNone(main())
            data = json.loads(creds.read_text())
            self.assertEqual(data["AA:BB"], {"keep": 1})
            self.assertNotIn("restore_token", data["AA:BB"])

    def test_update_credentials_holds_exclusive_lock(self):
        with tempfile.TemporaryDirectory() as config_home:
            dt = Path(config_home) / "doubletake"
            dt.mkdir(mode=0o700)
            creds = dt / "credentials.json"
            creds.write_text("{}")
            creds.chmod(0o600)
            with patch.dict(os.environ, {"XDG_CONFIG_HOME": config_home}):
                held = []

                def mutator(v):
                    # While the mutator runs the exclusive lock must be held:
                    # a non-blocking lock attempt on the same file must fail.
                    d = CTL["dfd"]("doubletake")
                    try:
                        lf = os.open(CTL["CREDS_LOCK"], os.O_RDWR | os.O_NOFOLLOW, dir_fd=d)
                        try:
                            with self.assertRaises(BlockingIOError):
                                fcntl.flock(lf, fcntl.LOCK_EX | fcntl.LOCK_NB)
                            held.append(True)
                        finally:
                            os.close(lf)
                    finally:
                        os.close(d)
                    v["locked"] = True

                self.assertTrue(CTL["update_credentials"](mutator))
                self.assertEqual(held, [True])
                self.assertEqual(json.loads(creds.read_text()), {"locked": True})


class PinNotInEnvTest(unittest.TestCase):
    def test_child_env_strips_doubletake_code(self):
        with patch.dict(os.environ, {"DOUBLETAKE_CODE": "1234", "PATH": os.environ.get("PATH", "")}, clear=False):
            env = RUN["child_env"]()
            self.assertNotIn("DOUBLETAKE_CODE", env)
            self.assertIn("PATH", env)

    def test_stream_popen_does_not_pass_doubletake_code(self):
        seen = {}

        def fake_popen(cmd, **kwargs):
            seen["env"] = kwargs.get("env")
            proc = MagicMock()
            proc.stdout = MagicMock()
            proc.stderr = MagicMock()
            proc.pid = 1
            proc.poll.return_value = 0
            proc.wait.return_value = 0
            return proc

        with patch.dict(os.environ, {"DOUBLETAKE_CODE": "9999"}, clear=False):
            with patch("subprocess.Popen", side_effect=fake_popen):
                with patch("selectors.DefaultSelector") as sel_cls:
                    sel = MagicMock()
                    sel.get_map.return_value = {}
                    sel.select.return_value = []
                    sel_cls.return_value = sel
                    with patch.object(sys, "stdin"):
                        RUN["stream"](["true"])
        self.assertIsNotNone(seen.get("env"))
        self.assertNotIn("DOUBLETAKE_CODE", seen["env"])


if __name__ == "__main__":
    unittest.main()
