import os
import runpy
import stat
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch


ROOT = Path(__file__).parents[1]
CTL = runpy.run_path(ROOT / "bin" / "omarchy-airplay-ctl")
RUN = runpy.run_path(ROOT / "bin" / "omarchy-airplay-run")
unescape = CTL["unescape"]
main = CTL["main"]
read = CTL["read"]
dfd = CTL["dfd"]
Streamer = RUN["Streamer"]
LINE_MAX = RUN["LINE_MAX"]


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
    def test_marker_roundtrip(self):
        with tempfile.TemporaryDirectory() as runtime:
            with patch.dict(os.environ, {"XDG_RUNTIME_DIR": runtime}, clear=False):
                self.assertFalse(CTL["virtual_marker_owned"]())
                CTL["virtual_marker_write"]()
                self.assertTrue(CTL["virtual_marker_owned"]())
                marker = Path(runtime) / "omarchy-airplay" / "virtual-output"
                self.assertEqual(marker.read_text(), "AIRPLAY\n")
                self.assertEqual(stat.S_IMODE(marker.stat().st_mode), 0o600)
                CTL["virtual_marker_clear"]()
                self.assertFalse(CTL["virtual_marker_owned"]())

    def test_virtual_off_refuses_preexisting_without_marker(self):
        with tempfile.TemporaryDirectory() as runtime:
            with patch.dict(os.environ, {"XDG_RUNTIME_DIR": runtime}, clear=False):
                with patch.object(sys, "argv", ["omarchy-airplay-ctl", "virtual-off"]):
                    with patch("subprocess.run") as run:
                        run.return_value.returncode = 0
                        run.return_value.stdout = '[{"name":"AIRPLAY","width":1920,"height":1080,"refreshRate":60,"scale":1}]'
                        run.return_value.stderr = ""
                        with self.assertRaises(SystemExit) as raised:
                            main()
                        self.assertEqual(raised.exception.code, 1)
                        # Must not attempt hyprctl output remove
                        for call in run.call_args_list:
                            args = call.args[0] if call.args else call[0][0]
                            self.assertNotEqual(args[:3], ["hyprctl", "output", "remove"])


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


if __name__ == "__main__":
    unittest.main()
