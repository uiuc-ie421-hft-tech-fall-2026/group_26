#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
tools_dir="$root/.tools"
verilator_version=v5.054
uvm_branch=uvm-2020-3.2-vlt
mkdir -p "$tools_dir"

for tool in git autoconf make g++ flex bison perl curl; do
    command -v "$tool" >/dev/null || { echo "missing build tool: $tool" >&2; exit 1; }
done

if [[ ! -d "$tools_dir/verilator-src/.git" ]]; then
    git clone --depth 1 --branch "$verilator_version" \
        https://github.com/verilator/verilator.git "$tools_dir/verilator-src"
fi
if [[ ! -f "$tools_dir/uvm-verilator/src/uvm_pkg.sv" ]]; then
    git clone --depth 1 --branch "$uvm_branch" \
        https://github.com/chipsalliance/uvm-verilator.git "$tools_dir/uvm-verilator"
fi

# Minimal RHEL images can omit this Perl core module used by Verilator's launcher.
if ! perl -MFindBin -e 1 >/dev/null 2>&1; then
    mkdir -p "$tools_dir/perl5"
    if [[ ! -f "$tools_dir/perl5/FindBin.pm" ]]; then
        curl -fL https://raw.githubusercontent.com/Perl/perl5/v5.32.0/dist/FindBin/lib/FindBin.pm \
            -o "$tools_dir/perl5/FindBin.pm"
    fi
fi

if [[ ! -x "$tools_dir/verilator-install/bin/verilator" ]]; then
    cd "$tools_dir/verilator-src"
    autoconf
    ./configure --prefix="$tools_dir/verilator-install"
    if ! command -v help2man >/dev/null; then
        touch verilator_gantt.1 verilator_profcfunc.1
    fi
    make -j "${JOBS:-4}"
    make install
fi

PERL5LIB="$tools_dir/perl5${PERL5LIB:+:$PERL5LIB}" \
    "$tools_dir/verilator-install/bin/verilator" --version
echo "UVM_HOME=$tools_dir/uvm-verilator"
