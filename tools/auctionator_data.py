#!/usr/bin/env python3
"""Auctionator's price history read from its saved variables: size, history length, day-to-day change, and the size
of one day as an Auctionite protocol 4 transfer.

Usage: tools/auctionator_data.py FILE... [--min-items N]

FILE is a copy of Auctionator's saved variables (Auctionator.lua). Only AUCTIONATOR_PRICE_DATABASE is read: per realm
either one CBOR string (C_EncodingUtil.SerializeCBOR) or a table of CBOR parts with "serialized" = true. Each item
holds, per day since 2020-01-01: h (highest scan minimum of the day), l (lowest, kept only when below h), a (highest
quantity), and m (the last minimum). A day counts as a full scan day when it holds at least half as many items as the
fullest day of that realm; change rates use pairs of full scan days only, since partial days hold only what the player
browsed.
"""
import argparse
import datetime
import re
import statistics
import struct
import sys
from dataclasses import dataclass
from typing import Final

import sync_bandwidth as sb

DAY_0: Final = datetime.date(2020, 1, 1)
FULL_DAY_SHARE: Final = 0.5
SUFFIX_BASE: Final = 14000  # Forever itemSuffix values are about this size (14301 seen in game); stands in for labels
PET_CAGE: Final = 82800     # Auctionite keys a caged pet as 82800:0:0:species
LUA_ESCAPES: Final = {ord("n"): 10, ord("r"): 13, ord("t"): 9, ord("a"): 7, ord("b"): 8, ord("f"): 12, ord("v"): 11,
                      ord("\\"): 92, ord('"'): 34, ord("'"): 39, ord("\n"): 10}


@dataclass(frozen=True, slots=True)
class Day:
    low: int
    quantity: int  # 0 when Auctionator had no quantity for the day


@dataclass(frozen=True, slots=True)
class Item:
    key: str                # Auctionator's key: "ID", "p:species", "gr:ID:suffix", "g:ID:ilvl"
    days: dict[int, Day]


def lua_unescape(raw: bytes) -> bytes:
    """The bytes of a Lua 5.1 string literal body as WoW writes saved variables."""
    out, i, n = bytearray(), 0, len(raw)
    while i < n:
        c = raw[i]
        if c != 92:
            out.append(c)
            i += 1
            continue
        nxt = raw[i + 1]
        if 48 <= nxt <= 57:
            j = i + 1
            while j < n and j < i + 4 and 48 <= raw[j] <= 57:
                j += 1
            value = int(raw[i + 1:j])
            if value > 255:
                raise ValueError(f"escape \\{value} out of range")
            out.append(value)
            i = j
        elif nxt in LUA_ESCAPES:
            out.append(LUA_ESCAPES[nxt])
            i += 2
        else:
            raise ValueError(f"unknown escape \\{chr(nxt)}")
    return bytes(out)


class Cbor:
    """RFC 8949 decoder for what C_EncodingUtil.SerializeCBOR writes: Lua strings arrive as byte strings and are
    returned as latin-1 str, maps as dict, arrays as list."""

    BREAK: Final = object()

    def __init__(self, data: bytes) -> None:
        if not data:
            raise ValueError("empty CBOR")
        self.data, self.pos = data, 0

    def length(self, info: int) -> int | None:
        if info < 24:
            return info
        if info == 31:
            return None
        size = {24: 1, 25: 2, 26: 4, 27: 8}.get(info)
        if size is None:
            raise ValueError(f"reserved additional info {info} at {self.pos}")
        value = int.from_bytes(self.data[self.pos:self.pos + size], "big")
        self.pos += size
        return value

    def item(self):
        ib = self.data[self.pos]
        self.pos += 1
        major, info = ib >> 5, ib & 31
        if major == 7:
            return self.simple(info)
        n = self.length(info)
        if major == 0:
            return n
        if major == 1:
            return -1 - n
        if major in (2, 3):
            if n is None:
                parts = []
                while (part := self.item()) is not self.BREAK:
                    parts.append(part)
                return "".join(parts)
            text = self.data[self.pos:self.pos + n].decode("latin-1")
            self.pos += n
            return text
        if major == 4:
            out = []
            while n is None or len(out) < n:
                value = self.item()
                if value is self.BREAK:
                    break
                out.append(value)
            return out
        if major == 5:
            out, count = {}, 0
            while n is None or count < n:
                key = self.item()
                if key is self.BREAK:
                    break
                out[key] = self.item()
                count += 1
            return out
        if major == 6:
            return self.item()
        raise ValueError(f"major type {major}")

    def simple(self, info: int):
        if info == 20:
            return False
        if info == 21:
            return True
        if info in (22, 23):
            return None
        if info == 31:
            return self.BREAK
        fmt = {25: ">e", 26: ">f", 27: ">d"}.get(info)
        if fmt is None:
            raise ValueError(f"simple value {info}")
        size = struct.calcsize(fmt)
        value = struct.unpack(fmt, self.data[self.pos:self.pos + size])[0]
        self.pos += size
        return value


def read_realms(path: str) -> dict[str, dict]:
    """realm -> {item key -> item table} from AUCTIONATOR_PRICE_DATABASE."""
    string_line = re.compile(rb'^\s*(?:\["((?:[^"\\]|\\.)*)"\]\s*=\s*)?"((?:[^"\\]|\\.)*)",?\s*$')
    open_line = re.compile(rb'^\s*\["((?:[^"\\]|\\.)*)"\]\s*=\s*\{\s*$')
    realms: dict[str, list[bytes]] = {}
    inside, current = False, None
    with open(path, "rb") as f:
        for line in f:
            if line.startswith(b"AUCTIONATOR_PRICE_DATABASE = {"):
                inside = True
                continue
            if not inside:
                continue
            if line.rstrip() == b"}":
                break
            if m := open_line.match(line):
                current = lua_unescape(m.group(1)).decode("utf-8")
                realms[current] = []
            elif m := string_line.match(line):
                if m.group(1) is not None:
                    realms[lua_unescape(m.group(1)).decode("utf-8")] = [lua_unescape(m.group(2))]
                elif current is not None:
                    realms[current].append(lua_unescape(m.group(2)))
            elif line.strip().startswith(b"}"):
                current = None
    if not inside:
        raise ValueError(f"no AUCTIONATOR_PRICE_DATABASE in {path}")
    out = {}
    for realm, parts in realms.items():
        items: dict = {}
        for part in parts:
            decoded = Cbor(part).item()
            if not isinstance(decoded, dict):
                raise ValueError(f"{realm}: part is {type(decoded).__name__}, not a map")
            items.update(decoded)
        items.pop("version", None)
        out[realm] = items
    return out


def to_items(raw: dict) -> list[Item]:
    items = []
    for key, data in raw.items():
        if not isinstance(data, dict) or "h" not in data:
            continue
        days = {}
        highs, lows, available = data.get("h") or {}, data.get("l") or {}, data.get("a") or {}
        for day, high in highs.items():
            d = int(day)
            low = lows.get(day, lows.get(d, high))
            days[d] = Day(int(low), int(available.get(day, available.get(d, 0)) or 0))
        items.append(Item(str(key), days))
    return items


def auctionite_key(key: str) -> str:
    """Auctionite's canonical key for an Auctionator key; suffix names and labels become stand-in suffix numbers of
    realistic size, since only the byte size matters here."""
    parts = key.split(":")
    if parts[0] == "p":
        return f"{PET_CAGE}:0:0:{int(parts[1])}"
    if parts[0] == "gr":
        label = parts[2]
        number = int(label) if label.isdigit() else sum(map(ord, label)) % 1000
        return f"{int(parts[1])}:0:{SUFFIX_BASE + number}"
    if parts[0] == "g":
        return f"{int(parts[1])}:{int(parts[2])}"
    return str(int(key))


def date(day: int) -> str:
    return (DAY_0 + datetime.timedelta(days=day)).isoformat()


def change_rate(items: list[Item], full: set[int], gap: int) -> tuple[int, float, float]:
    pairs = changed_low = changed_qty = 0
    for item in items:
        for day, today in item.days.items():
            later = item.days.get(day + gap)
            if later is None or day not in full or day + gap not in full:
                continue
            pairs += 1
            changed_low += later.low != today.low
            changed_qty += later.quantity != today.quantity
    if not pairs:
        return 0, 0.0, 0.0
    return pairs, changed_low / pairs, changed_qty / pairs


def report(label: str, realm: str, raw: dict, min_items: int) -> None:
    items = to_items(raw)
    if len(items) < min_items:
        return
    per_day: dict[int, int] = {}
    for item in items:
        for day in item.days:
            per_day[day] = per_day.get(day, 0) + 1
    fullest = max(per_day.values())
    full = {d for d, n in per_day.items() if n >= fullest * FULL_DAY_SHARE}
    kinds: dict[str, int] = {}
    for item in items:
        kind = item.key.split(":")[0] if ":" in item.key else "id"
        kinds[kind] = kinds.get(kind, 0) + 1
    lengths = sorted(len(item.days) for item in items)
    print(f"\n== {label} / {realm}: {len(items)} items; keys {kinds}")
    print(f"  days {date(min(per_day))} .. {date(max(per_day))}: {len(per_day)} days with data, {len(full)} full "
          f"scan days (>= {int(fullest * FULL_DAY_SHARE)} items; fullest {fullest})")
    print(f"  days per item: median {statistics.median(lengths):.0f}, mean {statistics.mean(lengths):.1f}, "
          f"p90 {lengths[int(len(lengths) * 0.9)]}, max {lengths[-1]}; {sum(lengths)} item-days")
    for gap in (1, 7):
        pairs, low, qty = change_rate(items, full, gap)
        print(f"  change over {gap} day(s) on full scan days: {pairs} pairs, low price changed {low:.0%}, "
              f"quantity changed {qty:.0%}")
    last_full = max(full)
    points = tuple(sorted((sb.Point(auctionite_key(i.key), (i.days[last_full].low, 0, i.days[last_full].quantity, 0))
                           for i in items if last_full in i.days), key=lambda p: p.item_key))
    header = len(f"S3~{realm}~Kara-~{sb.to_b36(last_full * 86400)}~{sb.to_b36(4)}~")
    text = sb.cost(sb.Payload.TEXT, header, points, (0, 2))
    p4 = sb.cost(sb.Payload.PROTOCOL4, header, points, (0, 2))
    print(f"  one day ({date(last_full)}, {len(points)} items, MinPrice and Quantity): protocol 3 text "
          f"{text.messages} messages, protocol 4 {p4.messages} ({p4.bytes} bytes, {p4.seconds_prefix() / 60:.1f} min "
          f"at 1 msg/s)")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("files", nargs="+")
    parser.add_argument("--min-items", type=int, default=1000)
    args = parser.parse_args()
    if args.min_items < 1:
        raise ValueError("--min-items must be at least 1")
    for path in args.files:
        label = re.sub(r"^Auctionator-|\.lua$", "", path.replace("\\", "/").rsplit("/", 1)[-1])
        for realm, raw in read_realms(path).items():
            report(label, realm, raw, args.min_items)
    return 0


if __name__ == "__main__":
    sys.exit(main())
