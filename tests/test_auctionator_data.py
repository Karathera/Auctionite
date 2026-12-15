"""Tests tools/auctionator_data.py on a synthetic Auctionator saved variables file. Run from the repository root:

    python3 tests/test_auctionator_data.py
"""

from __future__ import annotations

import struct
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from typing import Final

ROOT: Final = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))

import auctionator_data as ad  # noqa: E402


def cbor_head(major: int, n: int) -> bytes:
    if n < 24:
        return bytes([major << 5 | n])
    for info, size in ((24, 1), (25, 2), (26, 4), (27, 8)):
        if n < 1 << (8 * size):
            return bytes([major << 5 | info]) + n.to_bytes(size, "big")
    raise ValueError(n)


def cbor(value) -> bytes:
    """What C_EncodingUtil.SerializeCBOR writes for Lua values: strings as byte strings, tables as maps."""
    if isinstance(value, bool):
        return b"\xf5" if value else b"\xf4"
    if isinstance(value, int):
        return cbor_head(0, value) if value >= 0 else cbor_head(1, -1 - value)
    if isinstance(value, str):
        data = value.encode("latin-1")
        return cbor_head(2, len(data)) + data
    if isinstance(value, dict):
        return cbor_head(5, len(value)) + b"".join(cbor(k) + cbor(v) for k, v in value.items())
    raise TypeError(value)


def lua_string(data: bytes) -> str:
    """A Lua string literal as WoW writes saved variables: backslash, quote, newline, return and NUL escaped."""
    out = []
    for byte in data:
        if byte == 0:
            out.append("\\000")
        elif byte == 10:
            out.append("\\n")
        elif byte == 13:
            out.append("\\r")
        elif byte in (34, 92):
            out.append("\\" + chr(byte))
        else:
            out.append(chr(byte))
    return '"' + "".join(out) + '"'


ITEMS_A: Final = {
    "2589": {"h": {"2500": 120, "2501": 110}, "l": {"2500": 100}, "a": {"2500": 40, "2501": 35}, "m": 110},
    "gr:15231:15": {"h": {"2500": 9000, "2501": 9000}, "l": {}, "a": {"2500": 1, "2501": 2}, "m": 9000},
}
ITEMS_B: Final = {
    "p:39": {"h": {"2501": 70000}, "l": {}, "a": {"2501": 1}, "m": 70000},
}


def write_export(folder: Path) -> Path:
    single = {"10": {"h": {"2400": 5}, "l": {}, "a": {}, "m": 5}, "version": 2}
    lines = [
        "",
        "AUCTIONATOR_CONFIG = {",
        '["realm"] = "kept out",',
        "}",
        "AUCTIONATOR_PRICE_DATABASE = {",
        '["__dbversion"] = 8,',
        '["Placeholder"] = "\\161Gversion\\002",',  # {version = 2}, as Auctionator leaves an empty realm
        '["Parts Realm"] = {',
        lua_string(cbor(ITEMS_A)) + ",",
        lua_string(cbor(ITEMS_B)) + ",",
        '["serialized"] = true,',
        "},",
        '["Single Realm"] = ' + lua_string(cbor(single)) + ",",
        "}",
        "AUCTIONATOR_POSTING_HISTORY = {",
        "}",
    ]
    path = folder / "Auctionator-test.lua"
    path.write_bytes("\n".join(lines).encode("latin-1"))
    return path


class LuaStringTest(unittest.TestCase):
    def test_escapes(self):
        self.assertEqual(ad.lua_unescape(b'a\\000b\\n\\r\\\\\\"'), b'a\x00b\n\r\\"')
        self.assertEqual(ad.lua_unescape(b"\\65\\0661"), b"AB1")

    def test_bad_escapes_raise(self):
        with self.assertRaises(ValueError):
            ad.lua_unescape(b"\\256")
        with self.assertRaises(ValueError):
            ad.lua_unescape(b"\\q")


class CborTest(unittest.TestCase):
    def decode(self, data: bytes):
        return ad.Cbor(data).item()

    def test_integers_of_every_width(self):
        self.assertEqual(self.decode(b"\x17"), 23)
        self.assertEqual(self.decode(b"\x18\x18"), 24)
        self.assertEqual(self.decode(b"\x19\x01\x00"), 256)
        self.assertEqual(self.decode(b"\x1a\x00\x01\x00\x00"), 65536)
        self.assertEqual(self.decode(b"\x1b" + (2 ** 40).to_bytes(8, "big")), 2 ** 40)
        self.assertEqual(self.decode(b"\x20"), -1)
        self.assertEqual(self.decode(b"\x38\x63"), -100)

    def test_strings_maps_and_arrays(self):
        self.assertEqual(self.decode(b"\x43abc"), "abc")
        self.assertEqual(self.decode(b"\x63abc"), "abc")
        self.assertEqual(self.decode(b"\x82\x01\x02"), [1, 2])
        self.assertEqual(self.decode(b"\xa1\x41a\x01"), {"a": 1})

    def test_indefinite_lengths(self):
        self.assertEqual(self.decode(b"\x5f\x41a\x41b\xff"), "ab")
        self.assertEqual(self.decode(b"\x9f\x01\x02\xff"), [1, 2])
        self.assertEqual(self.decode(b"\xbf\x41a\x01\xff"), {"a": 1})

    def test_simple_values_floats_and_tags(self):
        self.assertEqual([self.decode(b) for b in (b"\xf4", b"\xf5", b"\xf6")], [False, True, None])
        self.assertEqual(self.decode(b"\xf9\x3c\x00"), 1.0)
        self.assertEqual(self.decode(b"\xfb" + struct.pack(">d", 1.5)), 1.5)
        self.assertEqual(self.decode(b"\xc1\x01"), 1)

    def test_bad_input_raises(self):
        with self.assertRaises(ValueError):
            ad.Cbor(b"")
        with self.assertRaises(ValueError):
            self.decode(b"\x1c")

    def test_round_trip_of_the_test_encoder(self):
        self.assertEqual(self.decode(cbor(ITEMS_A)), ITEMS_A)


class ExportTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.path = write_export(Path(self.tmp.name))
        self.realms = ad.read_realms(str(self.path))

    def tearDown(self):
        self.tmp.cleanup()

    def test_reads_single_and_split_realms(self):
        self.assertEqual(set(self.realms), {"Placeholder", "Parts Realm", "Single Realm"})
        self.assertEqual(self.realms["Parts Realm"], {**ITEMS_A, **ITEMS_B})
        self.assertEqual(list(self.realms["Single Realm"]), ["10"])

    def test_items_take_low_from_l_else_h(self):
        items = {i.key: i for i in ad.to_items(self.realms["Parts Realm"])}
        self.assertEqual(items["2589"].days[2500], ad.Day(100, 40))
        self.assertEqual(items["2589"].days[2501], ad.Day(110, 35))
        self.assertEqual(items["gr:15231:15"].days[2501], ad.Day(9000, 2))

    def test_missing_quantity_is_zero(self):
        items = ad.to_items(self.realms["Single Realm"])
        self.assertEqual(items[0].days[2400], ad.Day(5, 0))

    def test_no_price_database_raises(self):
        path = Path(self.tmp.name) / "other.lua"
        path.write_text("AUCTIONATOR_CONFIG = {\n}\n", encoding="utf-8")
        with self.assertRaises(ValueError):
            ad.read_realms(str(path))


class KeyTest(unittest.TestCase):
    def test_auctionite_keys(self):
        self.assertEqual(ad.auctionite_key("2589"), "2589")
        self.assertEqual(ad.auctionite_key("p:39"), "82800:0:0:39")
        self.assertEqual(ad.auctionite_key("gr:15231:15"), "15231:0:14015")
        self.assertEqual(ad.auctionite_key("g:100:226"), "100:226")
        named = ad.auctionite_key("gr:9807:of the Boar")
        self.assertTrue(named.startswith("9807:0:14"), named)

    def test_day_zero_is_2020_01_01(self):
        self.assertEqual(ad.date(0), "2020-01-01")
        self.assertEqual(ad.date(366), "2021-01-01")


class ChangeTest(unittest.TestCase):
    def test_change_rate_uses_full_days_only(self):
        items = [ad.Item("1", {1: ad.Day(10, 1), 2: ad.Day(10, 2), 3: ad.Day(20, 2)}),
                 ad.Item("2", {1: ad.Day(5, 1), 2: ad.Day(6, 1)})]
        pairs, low, qty = ad.change_rate(items, {1, 2}, 1)
        self.assertEqual(pairs, 2)
        self.assertEqual((low, qty), (0.5, 0.5))
        self.assertEqual(ad.change_rate(items, set(), 1), (0, 0.0, 0.0))


class CommandTest(unittest.TestCase):
    def test_reports_each_realm_with_enough_items(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = write_export(Path(tmp))
            result = subprocess.run([sys.executable, str(ROOT / "tools" / "auctionator_data.py"), str(path),
                                     "--min-items", "2"], capture_output=True, text=True, check=False)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("test / Parts Realm: 3 items", result.stdout)
        self.assertNotIn("Single Realm", result.stdout)
        self.assertIn("protocol 4", result.stdout)


if __name__ == "__main__":
    unittest.main()
