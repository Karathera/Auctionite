"""Tests tools/sync_bandwidth.py on small synthetic dumps. Run from the repository root:

    python3 tests/test_sync_bandwidth.py
"""

from __future__ import annotations

import subprocess
import sys
import tempfile
import unittest
import zlib
from pathlib import Path
from typing import Final

ROOT: Final = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))

import sync_bandwidth as sb  # noqa: E402

DUMP: Final = """AuctioniteDB = {
["version"] = 2,
}
AuctioniteDebugDB = {
["version"] = 1,
["Dumps"] = {
{
["House"] = "US-Alliance",
["Total"] = 6,
["Time"] = 1796448000,
["Client"] = 6,
["Auctions"] = {
"2589,1,100",
"2589,4,800",
"2589,1,300",
"2589,2,0",
"15210:0:1185,1,5000",
"82800:0:0:39,1,70000",
},
},
{
["House"] = "US-Alliance",
["Total"] = 2,
["Time"] = 1796449200,
["Client"] = 6,
["Auctions"] = {
"2589,1,100",
"15210:0:1185,1,4000",
},
},
},
}
"""


def write_dump(folder: Path) -> Path:
    path = folder / "AuctioniteAuctions.lua"
    path.write_text(DUMP, encoding="utf-8")
    return path


class NumbersTest(unittest.TestCase):
    def test_base36_writes_zero_as_nothing(self):
        self.assertEqual(sb.to_b36(0), "")
        self.assertEqual(sb.to_b36(35), "z")
        self.assertEqual(sb.to_b36(36), "10")
        with self.assertRaises(ValueError):
            sb.to_b36(-1)

    def test_varint_is_little_endian_base_128(self):
        self.assertEqual(sb.varint(0), b"\x00")
        self.assertEqual(sb.varint(127), b"\x7f")
        self.assertEqual(sb.varint(128), b"\x80\x01")
        self.assertEqual(sb.varint(300), b"\xac\x02")
        with self.assertRaises(ValueError):
            sb.varint(-1)

    def test_zigzag_interleaves_signs(self):
        self.assertEqual([sb.zigzag(n) for n in (0, -1, 1, -2, 2)], [0, 1, 2, 3, 4])

    def test_escaping_counts_nul_and_the_escape_byte(self):
        self.assertEqual(sb.escaped_length(b"\x00\x01\x02"), 5)
        self.assertEqual(sb.escaped_length(b"abc"), 3)

    def test_deflate_is_raw_and_round_trips(self):
        data = b"2589,100,200,6,3;" * 200
        self.assertEqual(zlib.decompress(sb.deflate(data), -15), data)


class DumpTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.scans = sb.read_dumps(str(write_dump(Path(self.tmp.name))))

    def tearDown(self):
        self.tmp.cleanup()

    def test_every_dump_is_one_scan(self):
        self.assertEqual([s.time for s in self.scans], [1796448000, 1796449200])

    def test_point_per_item_key_sorted(self):
        keys = [p.item_key for p in self.scans[0].points]
        self.assertEqual(keys, sorted(keys))
        self.assertEqual(set(keys), {"2589", "15210:0:1185", "82800:0:0:39"})

    def test_point_values_use_unit_buyout_and_skip_no_buyout(self):
        point = next(p for p in self.scans[0].points if p.item_key == "2589")
        # unit prices 100, 200, 300 (800 / 4); the auction without buyout is left out
        self.assertEqual(point.values, (100, 200, 6, 3))

    def test_lower_median_on_even_counts(self):
        scan = sb.to_scan(0, {"1": [(10, 1), (30, 1), (20, 1), (40, 1)]})
        self.assertEqual(scan.points[0].values, (10, 20, 4, 4))

    def test_no_dump_raises(self):
        path = Path(self.tmp.name) / "empty.lua"
        path.write_text("AuctioniteDB = {}\n", encoding="utf-8")
        with self.assertRaises(ValueError):
            sb.read_dumps(str(path))

    def test_delta_lists_changed_new_and_removed(self):
        old = sb.Scan(0, (sb.Point("1", (1, 1, 1, 1)), sb.Point("2", (2, 2, 2, 2)), sb.Point("3", (3, 3, 3, 3))))
        new = sb.Scan(1, (sb.Point("1", (1, 1, 1, 1)), sb.Point("2", (9, 2, 2, 2)), sb.Point("4", (4, 4, 4, 4))))
        changed, removed = sb.delta(old, new)
        self.assertEqual([p.item_key for p in changed], ["2", "4"])
        self.assertEqual(removed, ["3"])


class LayoutTest(unittest.TestCase):
    def test_columns_order_keys_by_item_id_and_store_median_as_difference(self):
        points = (sb.Point("10", (5, 5, 1, 1)), sb.Point("9:0:14301", (100, 150, 3, 1)))
        expected = (b"\x09\x02\x00\xba\xdf\x01"   # item 9, two key fields: 0 and zigzag(14301) = 28602
                    + b"\x01\x00"                # item 10 as difference 1, no key fields
                    + b"\x64\x05"                # MinPrice column: 100, 5
                    + b"\x32\x00")               # MedianPrice column as difference: 50, 0
        self.assertEqual(sb.binary_columns(points, (0, 1)), expected)

    def test_columns_take_negative_key_fields(self):
        self.assertEqual(sb.binary_columns((sb.Point("9:0:-3", (1, 1, 1, 1)),), (0,)), b"\x09\x02\x00\x05\x01")

    def test_median_below_minimum_raises(self):
        with self.assertRaises(ValueError):
            sb.binary_columns((sb.Point("1", (10, 9, 1, 1)),), (0, 1))

    def test_text_packing_keeps_records_whole(self):
        records = ["a" * 100] * 3
        cost = sb.pack_text(10, records)
        self.assertEqual(cost.messages, 2)
        self.assertEqual(cost.bytes, 2 * 10 + 201 + 100)

    def test_stream_split_counts_header_and_index_per_chunk(self):
        cost = sb.split_stream(30, 1000)
        self.assertEqual(cost.messages, 5)
        self.assertEqual(cost.bytes, 1000 + 5 * (30 + sb.STREAM_FIELD))

    def test_protocol4_carries_the_full_header_once(self):
        cost = sb.split_protocol4(30, 1000, 50)
        # first chunk: 30 + "zz~zz~1e~" = 39 bytes of header, 216 of data; later chunks: "C4~zz~zz~" = 9 bytes
        self.assertEqual(cost.messages, 5)
        self.assertEqual(cost.bytes, 1000 + 39 + 4 * 9)
        with self.assertRaises(ValueError):
            sb.split_protocol4(30, 0, 50)
        with self.assertRaises(ValueError):
            sb.split_protocol4(30, 1000, 0)

    def test_protocol4_never_needs_more_messages_than_full_headers(self):
        points = tuple(sb.Point(str(1000 + i * 7), (100 + i * 13 % 997, 100 + i * 13 % 997 + i % 50, 1 + i % 20,
                                                     1 + i % 5)) for i in range(3000))
        full = sb.cost(sb.Payload.COLUMNS_DEFLATE, 30, points, (0, 1, 2, 3))
        short = sb.cost(sb.Payload.PROTOCOL4, 30, points, (0, 1, 2, 3))
        self.assertLessEqual(short.messages, full.messages)
        self.assertLess(short.bytes, full.bytes)

    def test_send_time_counts_the_burst(self):
        self.assertEqual(sb.Cost(0, sb.PREFIX_BURST).seconds_prefix(), 0.0)
        self.assertEqual(sb.Cost(0, sb.PREFIX_BURST + 5).seconds_prefix(), 5.0)


class CommandTest(unittest.TestCase):
    def test_prints_every_payload_for_both_dumps(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = write_dump(Path(tmp))
            result = subprocess.run([sys.executable, str(ROOT / "tools" / "sync_bandwidth.py"), str(path)],
                                    capture_output=True, text=True, check=False)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("2 dumps", result.stdout)
        self.assertIn("protocol 4 (as decided)", result.stdout)
        self.assertIn("Delta 1796448000 -> 1796449200", result.stdout)


if __name__ == "__main__":
    unittest.main()
