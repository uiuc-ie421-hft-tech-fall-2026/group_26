# Historical CPU for the matched U55C replay

These three SystemVerilog files were copied unchanged from `baseline_core/rtl/`
at repository commit `455917e46138a91ac956a8f5da12f05df7456f78`.
The original baseline README identifies their historical source as revision
`34873bd`. Keep these separate from the current NettSend CPU: they implement
the historical baseline used by `U55C_MODE=legacy`.

The U55C build uses these files directly and does not need the standalone
`baseline_core` demo wrapper, host program, or build scripts.
