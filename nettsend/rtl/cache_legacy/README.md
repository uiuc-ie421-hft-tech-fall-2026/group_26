# Bundled historical cache RTL

These 12 SystemVerilog files were copied unchanged from
`archive/OOO_core/mp_ooo/rtl/` at repository commit
`455917e46138a91ac956a8f5da12f05df7456f78`.

The NettSend Makefile uses this directory by default for the cache adapter,
integration, and legacy cache benchmark targets. The historical OoO CPU,
synthesis scripts, and DesignWare IP are not required by these targets.
An explicit `make OOO=/path/to/mp_ooo ...` still selects an external cache tree.
