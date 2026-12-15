#!/usr/bin/env python3
"""Size and send time of one scan under each candidate Sync wire encoding, measured on a real /nite dump.

Usage: tools/sync_bandwidth.py DUMP [--house KEY] [--scanner NAME]

DUMP is a saved variables file holding AuctioniteDebugDB (written by /nite dump). Each dump becomes one scan: one
point per item key with MinPrice, MedianPrice (lower median), Quantity and Auctions over the unit buyout of each
auction; auctions without a buyout are skipped. The first dump is sent whole; with two or more dumps, each later one
is also sent as a delta against the one before it (changed and new points, plus the removed item keys).

The scan is measured as one item class: Sync sends each class on its own, which adds at most one partial message and
one header per class. Deflate is raw zlib at level 6 with memLevel 9: within 0.03% of the size of
C_EncodingUtil.CompressString's Deflate at its Default level on 44 exports presumed made in game on Retail (research
2026-12-14). Needs classic zlib; zlib-ng (Python on Windows) gives other bytes.
"""
import argparse
import base64
import enum
import re
import sys
import zlib
from dataclasses import dataclass
from typing import Final

MAX_LENGTH: Final = 255          # bytes per addon message (warcraft.wiki.gg)
PREFIX_RATE: Final = 1.0         # messages per second per prefix after the burst (warcraft.wiki.gg)
PREFIX_BURST: Final = 10         # messages per prefix before the rate applies (warcraft.wiki.gg)
CTL_BYTES_PER_SECOND: Final = 800  # ChatThrottleLib's default for traffic the prefix throttle does not cover
CTL_OVERHEAD: Final = 40         # bytes ChatThrottleLib counts per message on top of its text
STREAM_FIELD: Final = 6          # header bytes a chunk of a split payload needs for its index and count
STREAM_ID: Final = 36 * 36 - 1   # largest two-digit base-36 stream ID, so header sizes are worst case
B36: Final = "0123456789abcdefghijklmnopqrstuvwxyz"
FIELD_NAMES: Final = ("MinPrice", "MedianPrice", "Quantity", "Auctions")


@dataclass(frozen=True, slots=True)
class Point:
    item_key: str
    values: tuple[int, int, int, int]  # in FIELD_NAMES order


@dataclass(frozen=True, slots=True)
class Scan:
    time: int
    points: tuple[Point, ...]  # sorted by item_key, as Sync hashes them


class Payload(enum.Enum):
    TEXT = "text records"            # protocol 3 today: records packed whole into each message
    TEXT_DEFLATE = "text + deflate"  # one deflated payload per class, split over messages
    TEXT_DEFLATE_B64 = "text + deflate + base64"
    BINARY = "varint binary"
    BINARY_DEFLATE = "varint + deflate"
    COLUMNS_DEFLATE = "varint columns + deflate"
    PROTOCOL4 = "protocol 4 (as decided)"  # columns + deflate, full header in the first chunk only


@dataclass(frozen=True, slots=True)
class Cost:
    bytes: int
    messages: int

    def seconds_prefix(self) -> float:
        return max(0.0, (self.messages - PREFIX_BURST) / PREFIX_RATE)

    def seconds_ctl(self) -> float:
        return (self.bytes + self.messages * CTL_OVERHEAD) / CTL_BYTES_PER_SECOND


def to_b36(n: int) -> str:
    if n < 0:
        raise ValueError(f"negative value {n}")
    if n == 0:
        return ""
    digits = []
    while n:
        n, d = divmod(n, 36)
        digits.append(B36[d])
    return "".join(reversed(digits))


def zigzag(n: int) -> int:
    """Signed to unsigned for varints: 0, -1, 1, -2 become 0, 1, 2, 3. Item key fields after the item ID can be
    negative (itemSuffix on the legacy Auction House)."""
    return n * 2 if n >= 0 else -n * 2 - 1


def varint(n: int) -> bytes:
    if n < 0:
        raise ValueError(f"negative value {n}")
    out = bytearray()
    while True:
        low, n = n & 0x7F, n >> 7
        out.append(low | (0x80 if n else 0))
        if not n:
            return bytes(out)


def read_dumps(path: str) -> list[Scan]:
    """Every dump in the file as a scan, in file order."""
    record = re.compile(r'^\s*"([\w:\-]+),(\d+),(\d+)",?\s*$')
    dumps: list[tuple[int, dict[str, list[tuple[int, int]]]]] = []
    time, prices = 0, None
    with open(path, encoding="utf-8") as f:
        for line in f:
            if line.lstrip().startswith('["House"]'):
                prices = {}
                dumps.append((0, prices))
            elif m := re.match(r'^\s*\["Time"\]\s*=\s*(\d+)', line):
                if not dumps:
                    raise ValueError("Time before any House")
                dumps[-1] = (int(m.group(1)), dumps[-1][1])
            elif prices is not None and (m := record.match(line)):
                item_key, count, buyout = m.group(1), int(m.group(2)), int(m.group(3))
                if buyout > 0 and count > 0:
                    prices.setdefault(item_key, []).append((buyout // count, count))
    if not dumps:
        raise ValueError(f"no dump in {path}")
    return [to_scan(t, p) for t, p in dumps]


def to_scan(time: int, prices: dict[str, list[tuple[int, int]]]) -> Scan:
    points = []
    for item_key in sorted(prices):
        auctions = prices[item_key]
        units = sorted(unit for unit, _ in auctions)
        median = units[(len(units) - 1) // 2]
        quantity = sum(count for _, count in auctions)
        points.append(Point(item_key, (units[0], median, quantity, len(units))))
    return Scan(time, tuple(points))


def text_record(point: Point, fields: tuple[int, ...]) -> str:
    return ",".join([point.item_key] + [to_b36(point.values[i]) for i in fields])


def binary_records(points: tuple[Point, ...], fields: tuple[int, ...]) -> bytes:
    """Item keys sorted by item ID, each as the ID's difference from the last, the count of further key fields, the
    fields; then the values. The receiver sorts by item key again before hashing."""
    def numeric(p: Point) -> list[int]:
        return [int(part or 0) for part in p.item_key.split(":")]

    out, last_id = bytearray(), 0
    for p in sorted(points, key=numeric):
        key = numeric(p)
        out += varint(key[0] - last_id) + varint(len(key) - 1)
        for part in key[1:]:
            out += varint(zigzag(part))
        for i in fields:
            out += varint(p.values[i])
        last_id = key[0]
    return bytes(out)


def binary_columns(points: tuple[Point, ...], fields: tuple[int, ...]) -> bytes:
    """The item key column as in binary_records, then one column per field. MedianPrice is sent as its difference
    from MinPrice when both are selected, since it is never lower."""
    def numeric(p: Point) -> list[int]:
        return [int(part or 0) for part in p.item_key.split(":")]

    ordered = sorted(points, key=numeric)
    out, last_id = bytearray(), 0
    for p in ordered:
        key = numeric(p)
        out += varint(key[0] - last_id) + varint(len(key) - 1)
        for part in key[1:]:
            out += varint(zigzag(part))
        last_id = key[0]
    for i in fields:
        relative = i == 1 and 0 in fields
        for p in ordered:
            out += varint(p.values[i] - (p.values[0] if relative else 0))
    return bytes(out)


def deflate(data: bytes) -> bytes:
    compressor = zlib.compressobj(6, zlib.DEFLATED, -15, 9)
    return compressor.compress(data) + compressor.flush()


def escaped_length(data: bytes) -> int:
    """Length after escaping NUL, which addon messages cannot carry, with 0x01 as the escape byte."""
    return len(data) + data.count(0) + data.count(1)


def pack_text(header: int, records: list[str]) -> Cost:
    budget = MAX_LENGTH - header
    messages, length, total = 0, 0, 0
    for record in records:
        added = len(record) + (1 if length else 0)
        if length and length + added > budget:
            messages, total, length, added = messages + 1, total + header + length, 0, len(record)
        length += added
    if length:
        messages, total = messages + 1, total + header + length
    return Cost(total, messages)


def split_stream(header: int, length: int) -> Cost:
    budget = MAX_LENGTH - header - STREAM_FIELD
    messages = -(-length // budget)
    return Cost(length + messages * (header + STREAM_FIELD), messages)


def split_protocol4(header: int, length: int, points: int) -> Cost:
    """Decision 1b: the first chunk carries the scan header plus stream ID, chunk count and point count; every later
    chunk carries only "C4~<stream>~<index>~"."""
    if length <= 0 or points <= 0:
        raise ValueError("empty payload")
    first = header + len(f"{to_b36(STREAM_ID)}~{to_b36(36 * 36 - 1)}~{to_b36(points)}~")
    later = len(f"C4~{to_b36(STREAM_ID)}~{to_b36(36 * 36 - 1)}~")
    if first >= MAX_LENGTH or later >= MAX_LENGTH:
        raise ValueError("header leaves no room for data")
    rest = max(0, length - (MAX_LENGTH - first))
    messages = 1 + -(-rest // (MAX_LENGTH - later))
    return Cost(length + first + (messages - 1) * later, messages)


def cost(payload: Payload, header: int, points: tuple[Point, ...], fields: tuple[int, ...]) -> Cost:
    text = [text_record(p, fields) for p in points]
    if payload is Payload.TEXT:
        return pack_text(header, text)
    joined = ";".join(text).encode()
    if payload is Payload.TEXT_DEFLATE:
        return split_stream(header, escaped_length(deflate(joined)))
    if payload is Payload.TEXT_DEFLATE_B64:
        return split_stream(header, len(base64.b64encode(deflate(joined)).rstrip(b"=")))
    binary = binary_records(points, fields)
    if payload is Payload.BINARY:
        return split_stream(header, escaped_length(binary))
    if payload is Payload.BINARY_DEFLATE:
        return split_stream(header, escaped_length(deflate(binary)))
    if payload is Payload.COLUMNS_DEFLATE:
        return split_stream(header, escaped_length(deflate(binary_columns(points, fields))))
    if payload is Payload.PROTOCOL4:
        blob = escaped_length(deflate(binary_columns(points, fields)))
        return split_protocol4(header, blob, len(points))
    raise ValueError(f"unknown payload {payload}")


def delta(old: Scan, new: Scan) -> tuple[tuple[Point, ...], list[str]]:
    before = {p.item_key: p.values for p in old.points}
    after = {p.item_key for p in new.points}
    changed = tuple(p for p in new.points if before.get(p.item_key) != p.values)
    removed = sorted(k for k in before if k not in after)
    return changed, removed


def report(title: str, header: int, points: tuple[Point, ...], extra: Cost = Cost(0, 0)) -> None:
    print(f"\n{title}: {len(points)} points")
    print(f"  {'payload':<26}{'bytes':>9}{'msgs':>7}{'1 msg/s':>10}{'800 B/s':>10}")
    for fields, label in (((0, 1, 2, 3), "all fields"), ((0, 2), "MinPrice, Quantity")):
        print(f"  {label}")
        for payload in Payload:
            c = cost(payload, header, points, fields)
            c = Cost(c.bytes + extra.bytes, c.messages + extra.messages)
            print(f"    {payload.value:<24}{c.bytes:>9}{c.messages:>7}"
                  f"{c.seconds_prefix() / 60:>8.1f} m{c.seconds_ctl() / 60:>8.1f} m")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("dump")
    parser.add_argument("--house", default="US-Alliance")
    parser.add_argument("--scanner", default="Kara-")
    args = parser.parse_args()
    if not args.house or not args.scanner:
        raise ValueError("house and scanner must not be empty")

    scans = read_dumps(args.dump)
    header = len(f"S3~{args.house}~{args.scanner}~{to_b36(scans[0].time)}~{to_b36(4)}~")
    print(f"{len(scans)} dumps; header {header} bytes; send time after a {PREFIX_BURST}-message burst at "
          f"{PREFIX_RATE:g} msg/s (prefix throttle), or at ChatThrottleLib's {CTL_BYTES_PER_SECOND} B/s "
          f"(whispers outside instances)")
    report(f"Full scan {scans[0].time}", header, scans[0].points)
    for old, new in zip(scans, scans[1:]):
        changed, removed = delta(old, new)
        removed_cost = pack_text(header, removed)
        print(f"\nDelta {old.time} -> {new.time} ({(new.time - old.time) / 60:.0f} min): "
              f"{len(changed)} of {len(new.points)} points changed or new, {len(removed)} item keys removed "
              f"({removed_cost.bytes} bytes as text, counted below)")
        report("  Delta", header, changed, removed_cost)
    return 0


if __name__ == "__main__":
    sys.exit(main())
