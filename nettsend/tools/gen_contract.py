#!/usr/bin/env python3
"""Generate the version 1 SV package and C constants from one checked contract.

These files describe future version 1 hardware. They do not change the starter
frame-relative ISA. --check is read-only and fails for missing or stale outputs.
"""

from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
SCHEMA = ROOT / "contracts/nettsend_v1.json"
OUTPUT_SV = ROOT / "rtl/pkg/nettsend_v1_pkg.sv"
OUTPUT_C = ROOT / "sw/nettsend_v1.h"


def integer(value: int | str) -> int:
    if isinstance(value, bool) or not isinstance(value, (int, str)):
        raise ValueError(f"expected integer, got {value!r}")
    return int(value, 0) if isinstance(value, str) else value


def scalar_width(name: str) -> int | None:
    match = re.fullmatch(r"u([1-9][0-9]*)", name)
    return int(match[1]) if match else None


def validate(spec: dict) -> None:
    if spec["schema_version"] != 1:
        raise ValueError("unsupported schema version")
    used: set[str] = set()

    def reserve(name: str) -> None:
        if not re.fullmatch(r"[A-Z][A-Z0-9_]*", name) or name in used:
            raise ValueError(f"invalid or duplicate constant: {name}")
        used.add(name)

    for name, (bits, value) in spec["constants"].items():
        reserve(name)
        if not isinstance(bits, int) or not 1 <= bits <= 64 or not 0 <= integer(value) < 1 << bits:
            raise ValueError(f"constant does not fit: {name}")

    types: set[str] = set()
    for name, enum in spec["enums"].items():
        if not re.fullmatch(r"[a-z][a-z0-9_]*_t", name) or name in types:
            raise ValueError(f"invalid or duplicate type: {name}")
        types.add(name)
        bits = enum["bits"]
        if not isinstance(bits, int) or not 1 <= bits <= 32 or not enum["values"]:
            raise ValueError(f"invalid enum width/values: {name}")
        values = set()
        for item, value in enum["values"].items():
            reserve(item)
            value = integer(value)
            if not 0 <= value < 1 << bits or value in values:
                raise ValueError(f"invalid or duplicate enum value: {item}")
            values.add(value)

    for name, fields in spec["structs"].items():
        if not re.fullmatch(r"[a-z][a-z0-9_]*_t", name) or name in types or not fields:
            raise ValueError(f"invalid struct: {name}")
        names = set()
        for field, field_type in fields:
            if not re.fullmatch(r"[a-z][a-z0-9_]*", field) or field in names:
                raise ValueError(f"invalid or duplicate field: {field}")
            names.add(field)
            width = scalar_width(field_type)
            if not (width is not None and 1 <= width <= 64) and field_type not in types:
                raise ValueError(f"invalid or forward field type: {field_type}")
        types.add(name)

    mmio_size = integer(spec["constants"]["MMIO_SIZE"][1])
    addresses: set[int] = set()
    for name, offset, access in spec["registers"]:
        reserve("REG_" + name)
        offset = integer(offset)
        if offset % 4 or not 0 <= offset <= mmio_size - 4 or offset in addresses:
            raise ValueError(f"invalid or overlapping register: {name}")
        if access not in ("RO", "RW", "WO"):
            raise ValueError(f"invalid register access: {name}")
        addresses.add(offset)
    telemetry = spec["telemetry"]
    base, limit = integer(telemetry["base"]), integer(telemetry["limit"])
    if base % 8 or limit > mmio_size or base < 0 or limit <= base:
        raise ValueError("invalid telemetry region")
    for index, name in enumerate(telemetry["counters"]):
        for half, delta in (("LO", 0), ("HI", 4)):
            reserve(f"REG_TELEM_{name}_{half}")
            offset = base + 8 * index + delta
            if offset in addresses or offset + 4 > limit:
                raise ValueError("telemetry overlaps registers or exceeds its region")
            addresses.add(offset)

    cursor = 0
    for name, offset, size in spec["ticket_fields"]:
        reserve(f"TICKET_{name}_OFFSET")
        reserve(f"TICKET_{name}_SIZE")
        if offset != cursor or size <= 0:
            raise ValueError("ticket fields must be contiguous, nonempty, and nonoverlapping")
        cursor += size
    if cursor != integer(spec["constants"]["TICKET_BYTES"][1]):
        raise ValueError("ticket fields do not fill the declared payload")
    values = {name: integer(value) for name, (_, value) in spec["constants"].items()}
    if values["MAX_FRAME_BYTES"] > values["FRAME_SLOT_BYTES"]:
        raise ValueError("frame slot cannot hold the accepted frame envelope")
    if not 1 <= values["FRAME_SLOTS"] <= 256:
        raise ValueError("frame slot count does not fit the descriptor slot field")
    if any(values[name] <= 0 for name in ("RX_DESCRIPTOR_DEPTH", "TX_COMMAND_DEPTH", "ITCM_BYTES", "DTCM_BYTES")):
        raise ValueError("memory and queue capacities must be positive")


def constants(spec: dict) -> list[tuple[str, int, int]]:
    result = [(name, bits, integer(value)) for name, (bits, value) in spec["constants"].items()]
    result += [("REG_" + name, 32, integer(offset)) for name, offset, _ in spec["registers"]]
    for index, name in enumerate(spec["telemetry"]["counters"]):
        offset = integer(spec["telemetry"]["base"]) + 8 * index
        result += [(f"REG_TELEM_{name}_LO", 32, offset), (f"REG_TELEM_{name}_HI", 32, offset + 4)]
    for name, offset, size in spec["ticket_fields"]:
        result += [(f"TICKET_{name}_OFFSET", 32, offset), (f"TICKET_{name}_SIZE", 32, size)]
    return result


def render(spec: dict) -> tuple[str, str]:
    validate(spec)
    # Sort object keys for hashing only; preserve declared type dependency order.
    digest = hashlib.sha256(json.dumps(spec, sort_keys=True, separators=(",", ":")).encode()).hexdigest()
    banner = f"// Generated by tools/gen_contract.py; do not edit.\n// Source: contracts/nettsend_v1.json; SHA256 {digest}\n"
    sv = [banner, "package nettsend_v1_pkg;\n"]
    c = [banner, "#ifndef NETTSEND_V1_H\n#define NETTSEND_V1_H\n\n#include <stdint.h>\n\n"]
    for name, bits, value in constants(spec):
        digits = (bits + 3) // 4
        sv.append(f"  localparam logic [{bits-1}:0] NETTSEND_{name} = {bits}'h{value:0{digits}x};\n")
        macro = "UINT64_C" if bits > 32 else "UINT32_C"
        c.append(f"#define NETTSEND_{name} {macro}(0x{value:0{digits}x})\n")
    for name, enum in spec["enums"].items():
        bits = enum["bits"]
        entries = [f"    NETTSEND_{item} = {bits}'d{integer(value)}" for item, value in enum["values"].items()]
        sv.append(f"\n  typedef enum logic [{bits-1}:0] {{\n" + ",\n".join(entries) + f"\n  }} {name};\n")
        c.append("\n")
        for item, value in enum["values"].items():
            c.append(f"#define NETTSEND_{item} UINT32_C({integer(value)})\n")
    for name, fields in spec["structs"].items():
        sv.append("\n  typedef struct packed {\n")
        for field, field_type in fields:
            width = scalar_width(field_type)
            declaration = f"logic [{width-1}:0]" if width else field_type
            sv.append(f"    {declaration} {field};\n")
        sv.append(f"  }} {name};\n")
    sv.append("endpackage : nettsend_v1_pkg\n")
    c.append("\n/* SV packed structs are internal signals, not a C ABI or wire layout. */\n#endif /* NETTSEND_V1_H */\n")
    return "".join(sv), "".join(c)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="fail on stale/missing generated outputs without writing")
    args = parser.parse_args()
    try:
        spec = json.loads(SCHEMA.read_text())
        outputs = zip((OUTPUT_SV, OUTPUT_C), render(spec))
        stale = []
        for path, expected in outputs:
            if args.check:
                if not path.exists() or path.read_text() != expected:
                    stale.append(str(path.relative_to(ROOT)))
            else:
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(expected)
        if stale:
            print("stale contract outputs: " + ", ".join(stale) + "; run make contract", file=sys.stderr)
            return 1
    except (ValueError, KeyError, TypeError, OSError) as error:
        print(f"invalid contract: {error}", file=sys.stderr)
        return 1
    print("PASS contract-check" if args.check else "Generated SV package and C header for version 1")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
