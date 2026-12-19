"""Check real Makefile failure propagation in isolated fake tool environments."""

from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class BuildTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        shutil.copyfile(ROOT / "Makefile", self.root / "Makefile")
        for name in ("u55c", "nettsend-cmac"):
            destination = self.root / "fpga" / name
            destination.mkdir(parents=True)
            shutil.copyfile(ROOT / "fpga" / name / "build.mk", destination / "build.mk")
        for directory in ("tools", "tests/asm", "tests/fixtures", "sw", "cache/rtl/pkg", "sim/obj_pipeline", "sim/obj_integration"):
            (self.root / directory).mkdir(parents=True, exist_ok=True)
        (self.root / "cache/rtl/pkg/params.sv").write_text("")
        (self.root / "tests/asm/example.hex").write_text("0000006f\n")
        (self.root / "tools/asm2hex.py").write_text("")
        (self.root / "tests/fixtures/build_frame.py").write_text("")
        (self.root / "sw/frame_data.h").write_text("")
        self.executable("fake-verilator", 0)
        self.set_iss(0)

    def executable(self, name, status):
        path = self.root / name
        path.write_text(f"#!/bin/sh\nexit {status}\n")
        path.chmod(0o755)

    def set_iss(self, status):
        (self.root / "tools/rv32i_iss.py").write_text(
            "from pathlib import Path\nPath('iss-was-run').touch()\n" + f"raise SystemExit({status})\n"
        )

    def run_make(self, target, *extra):
        return subprocess.run([
            "make", target, f"PYTHON={sys.executable}", f"VERILATOR={self.root / 'fake-verilator'}",
            f"OOO={self.root / 'cache'}", "ASM_HEX=tests/asm/example.hex",
            "PIPELINE_SEEDS=1", "INTEGRATION_SEEDS=1", *extra,
        ], cwd=self.root, text=True, capture_output=True, timeout=20)

    def test_simulator_failure_cannot_be_hidden_by_a_stale_trace(self):
        for target, executable, directory in (
            ("test-pipeline", "Vtb_pipeline", "obj_pipeline"),
            ("test-integration", "Vtb_cache_integration", "obj_integration"),
        ):
            with self.subTest(target=target):
                self.executable(f"sim/{directory}/{executable}", 9)
                trace = self.root / f"sim/{directory}/dut.csv"
                trace.write_text("old trace that a comparator might accept\n")
                result = self.run_make(target)
                self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertFalse((self.root / "iss-was-run").exists())
                self.assertNotIn("PASS " + target, result.stdout)

    def test_reference_failure_is_fatal(self):
        self.executable("sim/obj_pipeline/Vtb_pipeline", 0)
        self.set_iss(7)
        result = self.run_make("test-pipeline")
        self.assertNotEqual(result.returncode, 0)
        self.assertTrue((self.root / "iss-was-run").exists())
        self.assertNotIn("PASS test-pipeline", result.stdout)

    def test_successful_simulation_and_comparison_pass(self):
        self.executable("sim/obj_pipeline/Vtb_pipeline", 0)
        result = self.run_make("test-pipeline")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertTrue((self.root / "iss-was-run").exists())
        self.assertIn("PASS test-pipeline", result.stdout)

    def test_missing_simulator_fails_instead_of_skipping(self):
        result = self.run_make("sim", "VERILATOR=/does/not/exist/verilator")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("missing Verilator", result.stdout)

    def test_cache_path_is_checked_and_overridable(self):
        self.assertEqual(self.run_make("check-cache").returncode, 0)
        result = self.run_make("check-cache", "OOO=/does/not/exist/cache")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("set OOO=", result.stdout)

    def test_bundled_cache_sources_exist_without_external_checkout(self):
        result = subprocess.run(
            ["make", "-n", "test-integration", "OOO="], cwd=ROOT,
            text=True, capture_output=True, timeout=20,
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        sources = [word for word in result.stdout.split()
                   if word.startswith("rtl/cache_legacy/") and word.endswith(".sv")]
        self.assertEqual(len(set(sources)), 12)
        for source in sources:
            self.assertTrue((ROOT / source).is_file(), source)
        self.assertNotIn("../archive", result.stdout)


class Elf2HexTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        sys.path.insert(0, str(ROOT / "tools"))

    def test_sparse_hex_and_region_check(self):
        import elf2hex

        # Two disjoint segments
        mem = {0xAAAAA000: 0x11, 0xAAAAA001: 0x22, 0xAAAAA002: 0x33, 0xAAAAA003: 0x44,
               0xAAAAD000: 0x55, 0xAAAAD001: 0x66, 0xAAAAD002: 0x77, 0xAAAAD003: 0x88}
        out = self.root / "out.hex"
        elf2hex.write_hex_from_mem(out, mem)
        text = out.read_text()
        self.assertIn("@aaaaa000", text)
        self.assertIn("@aaaad000", text)
        self.assertIn("44332211", text)

        regions = [("ram", 0xAAAAA000, 0xD000), ("rx", 0xAAAAD000, 0x1000)]
        elf2hex.check_regions([(0xAAAAA000, b"\x00" * 4)], regions)
        with self.assertRaises(SystemExit):
            elf2hex.check_regions([(0xAB000000, b"\x00" * 4)], regions)

    def test_frames_blob_prefix(self):
        import elf2hex
        import struct

        frames = struct.pack("<H", 2) + b"AB" + struct.pack("<H", 3) + b"CDE"
        blob = elf2hex.build_rx_blob(frames)
        self.assertEqual(blob[:4], struct.pack("<I", 2))
        self.assertEqual(blob[4:], frames)


if __name__ == "__main__":
    unittest.main()
