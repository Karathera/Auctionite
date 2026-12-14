"""Tests the status report of tools/link-addons.sh on a scratch WoW folder. Run from the repository root:

    python3 tests/test_link_addons.py
"""

from __future__ import annotations

import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from typing import Final

ROOT: Final = Path(__file__).resolve().parent.parent
SCRIPT: Final = ROOT / "tools" / "link-addons.sh"


class StatusTest(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.addons = self.tmp / "wow" / "_retail_" / "Interface" / "AddOns"
        self.addons.mkdir(parents=True)
        self.old = self.tmp / "old" / "AuctioniteFrame"
        self.old.mkdir(parents=True)
        os.symlink(ROOT / "Auctionite", self.addons / "Auctionite")
        os.symlink(self.old, self.addons / "AuctioniteFrame")
        os.symlink(self.tmp / "gone", self.addons / "AuctioniteGone")
        (self.addons / "AuctioniteLeftover").mkdir()
        (self.addons / "auctionitesync").mkdir()
        (self.addons / "OtherAddon").mkdir()

    def tearDown(self):
        shutil.rmtree(self.tmp)

    def status(self) -> list[str]:
        result = subprocess.run(["bash", str(SCRIPT), "status"], input=f"{self.tmp / 'wow'}\n", text=True,
                                capture_output=True, check=True)
        return result.stdout.splitlines()

    def test_stale_entries(self):
        lines = self.status()
        stale = [line.strip() for line in lines if line.strip().startswith("stale")]
        self.assertEqual(stale, [
            f"stale      AuctioniteFrame -> {self.old} (no such addon in this repo)",
            f"stale      AuctioniteGone -> {self.tmp / 'gone'} (no such addon in this repo)",
            "stale      AuctioniteLeftover (not a link; no such addon in this repo)",
        ])

    def test_repo_addons_unchanged(self):
        lines = [line.strip() for line in self.status()]
        self.assertIn("linked     Auctionite", lines)
        self.assertNotIn("stale      auctionitesync (not a link; no such addon in this repo)", lines,
                         "WoW ignores case in addon names, so a repo addon in other case is not stale")
        self.assertFalse(any("OtherAddon" in line for line in lines), "other addons are not listed")


if __name__ == "__main__":
    unittest.main()
