"""Contract consistency and malformed-input regression tests (standard library)."""

import copy
import importlib.util
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
MODULE = importlib.util.spec_from_file_location("gen_contract", ROOT / "tools/gen_contract.py")
gen = importlib.util.module_from_spec(MODULE)
MODULE.loader.exec_module(gen)


class ContractTests(unittest.TestCase):
    def setUp(self):
        self.spec = json.loads(gen.SCHEMA.read_text())

    def test_checked_in_outputs_are_current(self):
        sv, header = gen.render(self.spec)
        self.assertEqual(gen.OUTPUT_SV.read_text(), sv)
        self.assertEqual(gen.OUTPUT_C.read_text(), header)
        self.assertEqual(gen.render(copy.deepcopy(self.spec)), (sv, header))

    def test_all_constants_agree_between_languages(self):
        sv, header = gen.render(self.spec)
        for name, bits, value in gen.constants(self.spec):
            self.assertIn(f"NETTSEND_{name} = {bits}'h{value:0{(bits+3)//4}x};", sv)
            self.assertIn(f"#define NETTSEND_{name} UINT{'64' if bits > 32 else '32'}_C(0x{value:0{(bits+3)//4}x})", header)

    def test_ticket_layout_matches_external_receiver_contract(self):
        fields = {name: (offset, size) for name, offset, size in self.spec["ticket_fields"]}
        self.assertEqual(fields["MAGIC"], (0, 4))
        self.assertEqual(fields["TRIGGER_SEQUENCE"], (16, 8))
        self.assertEqual(fields["INGRESS_TIMESTAMP"], (48, 8))
        self.assertEqual(gen.integer(self.spec["constants"]["TICKET_MAGIC"][1]).to_bytes(4, "big"), b"NTSD")

    def test_sequence_and_timestamp_fields_remain_full_width(self):
        descriptor = dict(self.spec["structs"]["message_descriptor_t"])
        for name in ("feed_sequence", "slot_generation", "ingress_timestamp", "accept_timestamp"):
            self.assertEqual(descriptor[name], "u64")
        self.assertEqual(dict(self.spec["structs"]["pkt_response_t"])["context_generation"], "u64")

    def test_rejects_invalid_schemas(self):
        mutations = [
            lambda s: s.update(schema_version=2),
            lambda s: s["constants"].update(CUSTOM_OPCODE=[7, 128]),
            lambda s: s["enums"]["send_reason_t"]["values"].update(SEND_FULL=0),
            lambda s: s["structs"]["pkt_request_t"].append(["offset", "u32"]),
            lambda s: s["structs"]["pkt_request_t"].append(["invalid", "missing_t"]),
            lambda s: s["registers"].append(["OVERLAP", "0x004", "RO"]),
            lambda s: s["registers"].append(["UNALIGNED", "0x003", "RO"]),
            lambda s: s["registers"].append(["OUTSIDE", "0x1000", "RO"]),
            lambda s: s["registers"].append(["BAD_ACCESS", "0x040", "BAD"]),
            lambda s: s["telemetry"].update(base="0x000"),
            lambda s: s["telemetry"].update(limit="0x308"),
            lambda s: s["ticket_fields"].__setitem__(1, ["VERSION", 3, 2]),
            lambda s: s["constants"].update(TICKET_BYTES=[32, 55]),
            lambda s: s["constants"].update(FRAME_SLOT_BYTES=[32, 1024]),
            lambda s: s["constants"].update(FRAME_SLOTS=[32, 257]),
            lambda s: s["constants"].update(TX_COMMAND_DEPTH=[32, 0]),
        ]
        for mutation in mutations:
            with self.subTest(mutation=mutations.index(mutation)):
                invalid = copy.deepcopy(self.spec)
                mutation(invalid)
                with self.assertRaises(ValueError):
                    gen.validate(invalid)

    def test_check_mode_detects_stale_and_missing_files_without_writing(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            sv, header = root / "pkg.sv", root / "api.h"
            sv.write_text("stale\n")
            with patch.object(gen, "ROOT", root), patch.object(gen, "OUTPUT_SV", sv), patch.object(gen, "OUTPUT_C", header), patch.object(sys, "argv", ["gen_contract.py", "--check"]):
                self.assertEqual(gen.main(), 1)
            self.assertEqual(sv.read_text(), "stale\n")
            self.assertFalse(header.exists())


if __name__ == "__main__":
    unittest.main()
