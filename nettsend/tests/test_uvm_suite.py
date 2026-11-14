import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
from run_uvm_suite import generate
from rv32i_iss import CoreFault, ISS, Mem


class GeneratedProgramsTest(unittest.TestCase):
    def test_all_programs_terminate_with_expected_fault(self):
        with tempfile.TemporaryDirectory() as directory:
            for name, _, image, options in generate(Path(directory)):
                with self.subTest(name=name):
                    memory = Mem()
                    memory.load_hex32(image)
                    iss = ISS(memory, imem_faults=[options["imem_fault"]] if "imem_fault" in options else [],
                              dmem_faults=[options["dmem_fault"]] if "dmem_fault" in options else [],
                              initial_instret=0xfffffffc if options.get("rollover") else 0)
                    fault = None
                    for _ in range(1000):
                        # Synthetic independent times suffice to validate that
                        # the program executes; RTL runs use measured samples.
                        iss.csr_events[iss.order] = (iss.order + 40, iss.initial_instret + iss.order)
                        try:
                            iss.step()
                        except CoreFault as exc:
                            fault = exc.code
                            break
                        if iss.halted:
                            break
                    else:
                        self.fail("program did not terminate")
                    expected_fault = {"illegal": 1, "unsupported_csr": 2, "misaligned": 3,
                                      "data_error": 4, "fetch_error": 4}.get(name)
                    self.assertEqual(fault, expected_fault)
                    self.assertEqual(iss.halted, expected_fault is None)


if __name__ == "__main__":
    unittest.main()
