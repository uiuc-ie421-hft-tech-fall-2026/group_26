import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "tools/compare_uvm_iss.py"


class UvmIssComparisonTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.path = Path(self.tmp.name)
        # addi x1,x0,7; sw x1,0(x0); lw x2,0(x0); jal x0,0
        (self.path / "program.hex").write_text(
            "00700093\n00102023\n00002103\n0000006f\n")
        (self.path / "trace.csv").write_text(
            "order,pc,next_pc,inst,rd,rd_wdata,mem_addr,mem_rmask,mem_wmask,mem_wdata,mem_rdata,pkt_pop\n"
            "0,aaaaa000,aaaaa004,00700093,1,00000007,00000000,0,0,00000000,00000000,0\n"
            "1,aaaaa004,aaaaa008,00102023,0,00000000,00000000,0,f,00000007,00000000,0\n"
            "2,aaaaa008,aaaaa00c,00002103,2,00000007,00000000,f,0,00000000,00000007,0\n"
            "3,aaaaa00c,aaaaa00c,0000006f,0,00000000,00000000,0,0,00000000,00000000,0\n")
        (self.path / "csr.csv").write_text("order,cycle,instret\n")
        (self.path / "status.csv").write_text(
            "halted,code,pc,inst,value,terminator,reset_interrupted\n"
            "0,0,00000000,00000000,00000000,1,0\n")

    def run_compare(self, *extra):
        return subprocess.run([sys.executable, str(SCRIPT), "--mem", str(self.path / "program.hex"),
                               "--trace", str(self.path / "trace.csv"), "--csr", str(self.path / "csr.csv"),
                               "--status", str(self.path / "status.csv"), *extra],
                              text=True, capture_output=True)

    def test_store_load_and_terminator(self):
        result = self.run_compare()
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_corrupt_retirement_fails(self):
        path = self.path / "trace.csv"
        path.write_text(path.read_text().replace("2,aaaaa008,aaaaa00c,00002103,2,00000007",
                                                 "2,aaaaa008,aaaaa00c,00002103,2,00000008"))
        result = self.run_compare()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("retirement 2 rd_wdata", result.stderr)

    def test_wrong_next_pc_fails_even_if_later_trace_matches(self):
        path = self.path / "trace.csv"
        path.write_text(path.read_text().replace("0,aaaaa000,aaaaa004,", "0,aaaaa000,aaaaa010,"))
        result = self.run_compare()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("retirement 0 next_pc", result.stderr)

    def test_fault_and_injected_store_error(self):
        (self.path / "trace.csv").write_text(
            (self.path / "trace.csv").read_text().splitlines()[0] + "\n" +
            (self.path / "trace.csv").read_text().splitlines()[1] + "\n")
        (self.path / "status.csv").write_text(
            "halted,code,pc,inst,value,terminator,reset_interrupted\n"
            "1,4,aaaaa004,00102023,00000000,0,0\n")
        result = self.run_compare("--dmem-fault", "0")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotEqual(self.run_compare().returncode, 0)

    def test_cycle_csr_uses_recorded_sample(self):
        (self.path / "program.hex").write_text("c00020f3\n0000006f\n")
        (self.path / "trace.csv").write_text(
            "order,pc,next_pc,inst,rd,rd_wdata,mem_addr,mem_rmask,mem_wmask,mem_wdata,mem_rdata,pkt_pop\n"
            "0,aaaaa000,aaaaa004,c00020f3,1,00000012,00000000,0,0,00000000,00000000,0\n"
            "1,aaaaa004,aaaaa004,0000006f,0,00000000,00000000,0,0,00000000,00000000,0\n")
        (self.path / "csr.csv").write_text("order,cycle,instret\n0,0000000000000012,0000000000000000\n")
        result = self.run_compare()
        self.assertEqual(result.returncode, 0, result.stderr)
        (self.path / "csr.csv").write_text("order,cycle,instret\n")
        self.assertNotEqual(self.run_compare().returncode, 0)


if __name__ == "__main__":
    unittest.main()
