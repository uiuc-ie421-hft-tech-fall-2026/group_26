"""File bounds, segment layouts, BSS and RAM word addressing for the ELF loader."""

from pathlib import Path
import struct
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from elf2hex import DTCM_BASE, DTCM_BYTES, ITCM_BYTES, PACKET_BASE, RESET_PC, tcm_images, write_hex


def elf_image(loads, *, entry=RESET_PC, machine=243):
    ident = b"\x7fELF\x01\x01\x01" + bytes(9)
    header = struct.pack("<16sHHIIIIIHHHHHH", ident, 2, machine, 1, entry, 52, 0, 0, 52, 32, len(loads), 0, 0, 0)
    data = bytearray()
    phdrs = []
    for addr, physical, payload, memory_size, flags in loads:
        offset = 52 + 32 * len(loads) + len(data)
        phdrs.append(struct.pack("<8I", 1, offset, addr, physical, len(payload), memory_size, flags, 1))
        data.extend(payload)
    return header + b"".join(phdrs) + data


TEXT = (RESET_PC, RESET_PC, b"\x6f\x00\x00\x00", 4, 5)


class LoaderTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.elf = self.root / "test.elf"

    def load(self, segments, *, packet=None, **header):
        self.elf.write_bytes(elf_image(segments, **header))
        return tcm_images(self.elf, packet)

    def test_loads_separate_segments_bss_and_runtime_packet(self):
        packet = bytes(range(52))
        data = (DTCM_BASE + 4, DTCM_BASE + 4, b"\x12\x34\x56", 9, 6)
        rodata = (DTCM_BASE + 20, DTCM_BASE + 20, b"abcd", 4, 4)
        itcm, dtcm = self.load([rodata, TEXT, data], packet=packet)
        self.assertEqual((len(itcm), len(dtcm)), (ITCM_BYTES, DTCM_BYTES))
        self.assertEqual(itcm[:8], TEXT[2] + bytes(4))
        self.assertEqual(dtcm[:24], bytes(4) + data[2] + bytes(13) + rodata[2])
        self.assertEqual(dtcm[0x7000:0x7034], packet)
        self.assertEqual(dtcm[0x7034:], bytes(DTCM_BYTES - 0x7034))

    def test_hex_word_index_and_little_endian_lanes(self):
        output = self.root / "words.hex"
        write_hex(output, b"\x11\x22\x33\x44\x55", 0)
        self.assertEqual(output.read_text(), "@00000000\n44332211\n00000055\n")

    def test_rejects_out_of_range_overlap_and_bad_permissions(self):
        for address, size, flags in (
            (RESET_PC + ITCM_BYTES - 4, 8, 5),
            (RESET_PC + 2, 4, 5),
            (DTCM_BASE - 4, 8, 6),
            (PACKET_BASE - 4, 8, 6),
            (PACKET_BASE, 4, 6),
            (0xAAAB7800, 4, 6),
            (DTCM_BASE, 4, 5),
            (0xFFFFFFFC, 8, 6),
        ):
            with self.subTest(address=hex(address), size=size, flags=flags):
                with self.assertRaises(ValueError):
                    self.load([TEXT, (address, address, b"1234", size, flags)])

    def test_rejects_truncation_and_missing_entry_bytes(self):
        blob = elf_image([TEXT])
        for length in (10, 60, len(blob) - 1):
            self.elf.write_bytes(blob[:length])
            with self.assertRaises(ValueError):
                tcm_images(self.elf)
        with self.assertRaisesRegex(ValueError, "file-backed"):
            self.load([(RESET_PC, RESET_PC, b"", 4, 5)])

    def test_rejects_wrong_entry_architecture_size_and_physical_address(self):
        with self.assertRaisesRegex(ValueError, "entry point"):
            self.load([TEXT], entry=RESET_PC + 4)
        with self.assertRaisesRegex(ValueError, "RV32"):
            self.load([TEXT], machine=62)
        with self.assertRaisesRegex(ValueError, "physical"):
            self.load([(TEXT[0], TEXT[1] + 4, *TEXT[2:])])
        with self.assertRaisesRegex(ValueError, "bounds"):
            self.load([(TEXT[0], TEXT[1], TEXT[2], 3, TEXT[4])])
        for size in (0, 51, 53):
            with self.assertRaisesRegex(ValueError, "52-byte"):
                self.load([TEXT], packet=bytes(size))
