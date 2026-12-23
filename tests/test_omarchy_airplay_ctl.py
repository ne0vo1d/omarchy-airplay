import os
import runpy
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch


CTL = runpy.run_path(
    Path(__file__).parents[1] / "bin" / "omarchy-airplay-ctl"
)
unescape = CTL["unescape"]
main = CTL["main"]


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


if __name__ == "__main__":
    unittest.main()
