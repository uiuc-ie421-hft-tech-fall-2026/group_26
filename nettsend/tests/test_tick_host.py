"""Host oracle: tick_host vs build_frame.simulate_book on named edge sequences."""

from __future__ import annotations

import subprocess
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tests" / "fixtures"))

import build_frame  # noqa: E402


class TickHostOracle(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        subprocess.check_call(
            [sys.executable, str(ROOT / "tests/fixtures/build_frame.py")],
            cwd=ROOT,
        )
        subprocess.check_call(["make", "-C", str(ROOT), "host"])

    def _run_host(self, frames_bin: Path) -> dict:
        out = subprocess.check_output(
            [str(ROOT / "sw/tick_host"), str(frames_bin)],
            cwd=ROOT,
            text=True,
        )
        got = {}
        for line in out.splitlines():
            parts = line.split()
            if len(parts) >= 2 and parts[0] in {
                "best_bid",
                "best_ask",
                "flags",
                "dropped",
                "missing_deletes",
                "messages",
            }:
                got[parts[0]] = int(parts[1])
        return got

    def test_default_sequence(self):
        ref = build_frame.simulate_book(build_frame.SEQUENCE)
        got = self._run_host(ROOT / "tests/fixtures/frames.bin")
        self.assertEqual(got["best_bid"], ref["best_bid"])
        self.assertEqual(got["best_ask"], ref["best_ask"])
        self.assertEqual(got["flags"], ref["flags"])
        self.assertEqual(got["dropped"], ref["dropped"])
        self.assertEqual(got["missing_deletes"], ref["missing_deletes"])

    def test_edge_sequences(self):
        for name, seq in build_frame.EDGE_SEQUENCES.items():
            with self.subTest(name=name):
                path = ROOT / "tests/fixtures/edges" / f"{name}.bin"
                self.assertTrue(path.exists(), f"missing {path}")
                ref = build_frame.simulate_book(seq)
                got = self._run_host(path)
                self.assertEqual(got["best_bid"], ref["best_bid"], name)
                self.assertEqual(got["best_ask"], ref["best_ask"], name)
                self.assertEqual(got["flags"], ref["flags"], name)
                self.assertEqual(got["dropped"], ref["dropped"], name)
                self.assertEqual(
                    got["missing_deletes"], ref["missing_deletes"], name
                )


if __name__ == "__main__":
    unittest.main()
