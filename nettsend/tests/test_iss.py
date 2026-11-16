"""Independent reference corner cases and toolchain cross-check of encodings."""

from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
from asm2hex import assemble, enc_i
from rv32i_iss import CoreFault, ISS, Mem, validate_encoding


class ReferenceTests(unittest.TestCase):
    def execute(self, program, **kwargs):
        blob = assemble(program)
        memory = Mem()
        memory.bytes.update({0xaaaaa000+i:b for i,b in enumerate(blob)})
        iss = ISS(memory, **kwargs)
        rows = []
        for _ in range(100):
            rows.append(iss.step())
            if iss.halted: return iss, rows
        self.fail("program did not finish")

    def test_signed_load_trace_is_unsigned_bit_pattern(self):
        iss, rows = self.execute("li a0, -1\nsw a0, 0(x0)\nlb a1, 1(x0)\nlh a2, 2(x0)\nj .")
        self.assertEqual(rows[2]["rd_wdata"], 0xffffffff)
        self.assertEqual(rows[3]["rd_wdata"], 0xffffffff)
        self.assertEqual(iss.x[11:13], [0xffffffff,0xffffffff])

    def test_unsigned_li_does_not_corrupt_branch_labels(self):
        iss, rows = self.execute("li a0, 0xffffffff\nbeq a0, a0, good\n.word 0xffffffff\ngood:\nli a1, 5\nj .")
        self.assertEqual(iss.x[11], 5)
        self.assertEqual(len(rows), 4)
        self.assertEqual(rows[1]["next_pc"], 0xaaaaa00c)
        self.assertEqual(rows[-1]["next_pc"], rows[-1]["pc"])

    def test_x0_write_has_no_architectural_trace_data(self):
        iss, rows = self.execute("addi x0, x0, 123\nj .")
        self.assertEqual(iss.x[0], 0)
        self.assertEqual(rows[0]["rd_wdata"], 0)

    def test_instret_excludes_current_read(self):
        iss, _ = self.execute("rdinstret a0\nrdinstret a1\nj .")
        self.assertEqual(iss.x[10:12], [0,1])

    def test_reserved_instructions_and_csr_writes_fault(self):
        for word, code in ((0xffffffff,1),(0x00100073,1),(0x02000533,1),(enc_i(0xc00,0,1,10,0x73),2),(enc_i(0xc00,1,2,10,0x73),2)):
            with self.subTest(word=word), self.assertRaises(CoreFault) as caught:
                self.execute(f".word {word:#x}")
            self.assertEqual(caught.exception.code, code)

    def test_misaligned_memory_and_taken_target_fault_before_effects(self):
        for instruction in ("lw a0, 1(x0)", "sw a0, 2(x0)", "jal ra, 2"):
            with self.subTest(instruction=instruction), self.assertRaises(CoreFault) as caught:
                self.execute(instruction)
            self.assertEqual(caught.exception.code,3)

    def test_counter_read_requires_independent_cycle_sample(self):
        with self.assertRaisesRegex(RuntimeError, "independent testbench"):
            self.execute("rdcycle a0\nj .")

    def test_encodings_match_llvm(self):
        prefix = next((p for p in (Path('/opt/homebrew/opt/llvm/bin'),Path('/usr/local/opt/llvm/bin')) if (p/'clang').exists()), None)
        compiler = str(prefix/'clang') if prefix else shutil.which('clang')
        objcopy = str(prefix/'llvm-objcopy') if prefix else shutil.which('llvm-objcopy')
        linker = shutil.which('ld.lld')
        if not compiler or not objcopy or not linker:
            self.skipTest('LLVM compiler, objcopy, and lld needed for independent encoding check')
        program = "li a0, 0xffffffff\nbeq a0, a0, target\naddi a1, x0, 7\ntarget:\nrdcycle a2\nrdcycleh a3\nrdinstret a4\nrdinstreth a5\nfence\nj .\n"
        with tempfile.TemporaryDirectory() as name:
            directory=Path(name)
            source, elf, binary=(directory/n for n in ('check.S','check.elf','check.bin'))
            source.write_text('.text\n.option norvc\n.option norelax\n.globl _start\n_start:\n'+program)
            subprocess.run([compiler,'--target=riscv32','-march=rv32i_zicsr','-mabi=ilp32','-nostdlib',f'--ld-path={linker}','-Wl,-Ttext=0xaaaaa000','-Wl,-e,_start',str(source),'-o',str(elf)],check=True,capture_output=True)
            subprocess.run([objcopy,'-O','binary','--only-section=.text',str(elf),str(binary)],check=True,capture_output=True)
            self.assertEqual(assemble(program),binary.read_bytes())


if __name__ == '__main__':
    unittest.main()
