#!/usr/bin/env bash

set -euo pipefail

DIS_DIR="../mp_ooo/disassembly"
SPIKE_DIR="../mp_ooo/spike"
ANALYSIS_DIR="../mp_ooo/analysis"

mkdir -p "$ANALYSIS_DIR"

[ -d "$DIS_DIR" ]   || { echo "Error: missing $DIS_DIR";   exit 1; }
[ -d "$SPIKE_DIR" ] || { echo "Error: missing $SPIKE_DIR"; exit 1; }

shopt -s nullglob
dis_files=("$DIS_DIR"/*.dis)
[ ${#dis_files[@]} -gt 0 ] || { echo "Error: no .dis files in $DIS_DIR"; exit 1; }

find_matching_spike_log() {
    local base="$1"
    local candidates=(
        "$SPIKE_DIR/$base.log"  "$SPIKE_DIR/$base.txt"
        "$SPIKE_DIR/$base.out"  "$SPIKE_DIR/$base.spike"
        "$SPIKE_DIR/${base}_spike.log" "$SPIKE_DIR/${base}_spike.txt"
    )
    for f in "${candidates[@]}"; do
        [ -f "$f" ] && echo "$f" && return 0
    done
    for f in "$SPIKE_DIR"/*; do
        [ -f "$f" ] || continue
        [[ "$(basename "$f")" == *"$base"* ]] && echo "$f" && return 0
    done
    return 1
}

for dis_file in "${dis_files[@]}"; do
    base="$(basename "$dis_file" .dis)"
    out_file="$ANALYSIS_DIR/${base}_analysis.txt"

    spike_file=""
    spike_file="$(find_matching_spike_log "$base")" || spike_file=""

    echo "Analyzing $base ..."

    awk -v DISFILE="$dis_file" -v SPIKEFILE="$spike_file" '
    BEGIN {
        IGNORECASE = 1

        split("lb lbu lh lhu lw lwu ld", a, " ")
        for (i in a) load_list[a[i]] = 1

        split("sb sh sw sd", a, " ")
        for (i in a) store_list[a[i]] = 1

        split("beq bne blt bge bltu bgeu beqz bnez blez bgez bltz bgtz j jr jal jalr ret call tail", a, " ")
        for (i in a) branch_list[a[i]] = 1

        split("add addi addiw addw sub subw mul mulh mulhsu mulhu mulw div divu divw divuw rem remu remw remuw and andi or ori xor xori sll slli sllw slliw srl srli srlw srliw sra srai sraw sraiw slt slti sltu sltiu lui auipc li mv not neg seqz snez sltz sgtz nop", a, " ")
        for (i in a) arith_list[a[i]] = 1

        dis_count = spike_count = 0
        total_loads = total_stores = total_branches = total_arith = 0

        spike_total_exec = 0
        spike_loads = spike_stores = spike_branches = spike_arith = spike_unknown = 0

        shared_pc_count = encoding_match_count = encoding_mismatch_count = 0
        missing_in_spike_count = spike_extra_count = 0
        bad_idx = missing_idx = extra_idx = 0
    }

    function norm_hex(x,   y) {
        y = tolower(x)
        gsub(/^0x/, "", y)
        gsub(/[^0-9a-f]/, "", y)
        sub(/^0+/, "", y)
        return (y == "") ? "0" : y
    }

    function categorize_dis(mn) {
        if      (mn in load_list)   { load_count[mn]++;   total_loads++ }
        else if (mn in store_list)  { store_count[mn]++;  total_stores++ }
        else if (mn in branch_list) { branch_count[mn]++; total_branches++ }
        else if (mn in arith_list)  { arith_count[mn]++;  total_arith++ }
    }

    function parse_dis_line(line,   n, tok, i, pc, enc, mn, t) {
        if (line !~ /^[[:space:]]*[0-9a-fA-F]+:/) return

        n = split(line, tok, /[[:space:]]+/)
        pc = enc = mn = ""

        for (i = 1; i <= n; i++) {
            t = tok[i]
            if (pc == "" && t ~ /^[0-9a-fA-F]+:$/) {
                sub(/:$/, "", t); pc = norm_hex(t); continue
            }
            if (enc == "" && pc != "" && t ~ /^(0x)?[0-9a-fA-F]{4,8}$/) {
                enc = norm_hex(t); continue
            }
            if (enc != "" && mn == "") {
                t = tolower(t)
                gsub(/[,():<>]/, "", t)
                if (t != "") { mn = t; break }
            }
        }

        if (pc == "" || enc == "") return

        if (!(pc in dis_pc_seen)) {
            dis_pc_seen[pc] = 1
            dis_encoding[pc] = enc
            dis_mnemonic[pc] = (mn == "") ? "?" : mn
            dis_order[++dis_count] = pc
            if (mn != "") categorize_dis(mn)
        }
    }

    function parse_spike_line(line,   m, pc, enc, mn) {
        if (match(line, /core[[:space:]]+[0-9]+:[[:space:]]+[0-9]+[[:space:]]+(0x[0-9a-fA-F]+)[[:space:]]+\((0x[0-9a-fA-F]+)\)/, m)) {
            pc  = norm_hex(m[1])
            enc = norm_hex(m[2])

            spike_total_exec++

            # Categorize every execution using disassembly mnemonic lookup
            if (pc in dis_mnemonic) {
                mn = dis_mnemonic[pc]
                if      (mn in load_list)   { spike_load_count[mn]++;   spike_loads++ }
                else if (mn in store_list)  { spike_store_count[mn]++;  spike_stores++ }
                else if (mn in branch_list) { spike_branch_count[mn]++; spike_branches++ }
                else if (mn in arith_list)  { spike_arith_count[mn]++;  spike_arith++ }
                else                        { spike_unknown++ }
            } else {
                spike_unknown++
            }

            # Deduplicate for PC comparison only
            if (!(pc in spike_pc_seen)) {
                spike_pc_seen[pc] = 1
                spike_encoding[pc] = enc
                spike_order[++spike_count] = pc
            }
        }
    }

    END {
        # Parse disassembly first so mnemonic table is ready for spike lookup
        while ((getline line < DISFILE) > 0)  parse_dis_line(line)
        close(DISFILE)

        if (SPIKEFILE != "") {
            while ((getline line < SPIKEFILE) > 0) parse_spike_line(line)
            close(SPIKEFILE)
        }

        print "=================================================="
        print "Disassembly + Spike Analysis Report"
        print "=================================================="
        print ""
        print "Disassembly file : " DISFILE
        print "Spike log file   : " (SPIKEFILE != "" ? SPIKEFILE : "NOT FOUND")
        print ""

        # ---- Disassembly static counts ----
        print "============ Disassembly Instruction Mix (static) ============"
        print ""
        print "LOADS: " total_loads
        for (k in load_count)   print "  " k ": " load_count[k]
        print ""
        print "STORES: " total_stores
        for (k in store_count)  print "  " k ": " store_count[k]
        print ""
        print "BRANCHES/JUMPS: " total_branches
        for (k in branch_count) print "  " k ": " branch_count[k]
        print ""
        print "ARITHMETIC/LOGIC: " total_arith
        for (k in arith_count)  print "  " k ": " arith_count[k]
        print ""
        print "Total categorized (static): " (total_loads + total_stores + total_branches + total_arith)
        print "Total unique PCs in disassembly: " dis_count
        print ""

        # ---- Spike dynamic execution counts ----
        if (SPIKEFILE != "") {
            print "============ Spike Execution Instruction Mix (dynamic) ============"
            print ""
            print "TOTAL INSTRUCTIONS EXECUTED: " spike_total_exec
            print ""
            print "LOADS executed: " spike_loads
            for (k in spike_load_count)   print "  " k ": " spike_load_count[k]
            print ""
            print "STORES executed: " spike_stores
            for (k in spike_store_count)  print "  " k ": " spike_store_count[k]
            print ""
            print "BRANCHES/JUMPS executed: " spike_branches
            for (k in spike_branch_count) print "  " k ": " spike_branch_count[k]
            print ""
            print "ARITHMETIC/LOGIC executed: " spike_arith
            for (k in spike_arith_count)  print "  " k ": " spike_arith_count[k]
            print ""
            print "Unknown/uncategorized: " spike_unknown
            print ""

            if (spike_total_exec > 0) {
                printf("Load  %%: %.2f%%\n", 100.0 * spike_loads    / spike_total_exec)
                printf("Store %%: %.2f%%\n", 100.0 * spike_stores   / spike_total_exec)
                printf("Branch%%: %.2f%%\n", 100.0 * spike_branches / spike_total_exec)
                printf("Arith %%: %.2f%%\n", 100.0 * spike_arith    / spike_total_exec)
                print ""
            }
        }

        # ---- PC comparison ----
        print "============ Disassembly vs Spike PC Comparison ============"
        print ""

        if (SPIKEFILE == "") {
            print "No matching Spike log found."
            exit
        }

        for (i = 1; i <= dis_count; i++) {
            pc = dis_order[i]
            if (pc in spike_encoding) {
                shared_pc_count++
                if (dis_encoding[pc] == spike_encoding[pc]) {
                    encoding_match_count++
                } else {
                    encoding_mismatch_count++
                    bad_pc[++bad_idx] = pc
                }
            } else {
                missing_in_spike_count++
                missing_pc[++missing_idx] = pc
            }
        }

        for (i = 1; i <= spike_count; i++) {
            pc = spike_order[i]
            if (!(pc in dis_pc_seen)) {
                spike_extra_count++
                extra_pc[++extra_idx] = pc
            }
        }

        print "Disassembly unique PCs        : " dis_count
        print "Spike unique PCs              : " spike_count
        print "Shared PCs                    : " shared_pc_count
        print "Encoding matches              : " encoding_match_count
        print "Encoding mismatches           : " encoding_mismatch_count
        print "Disassembly PCs missing spike : " missing_in_spike_count
        print "Spike PCs missing disassembly : " spike_extra_count
        print ""

        if (shared_pc_count > 0)
            printf("Encoding match rate: %.2f%%\n\n", 100.0 * encoding_match_count / shared_pc_count)
        else
            print "Encoding match rate: N/A\n"

        if (encoding_mismatch_count == 0)
            print "RESULT: All shared PCs match by raw encoding."
        else
            print "RESULT: Some shared PCs do NOT match by raw encoding."
        print ""

        if (bad_idx > 0) {
            print "Encoding mismatches (first 20):"
            n = (bad_idx < 20 ? bad_idx : 20)
            for (i = 1; i <= n; i++) {
                pc = bad_pc[i]
                print "  PC 0x" pc " : dis=0x" dis_encoding[pc] " (" dis_mnemonic[pc] "), spike=0x" spike_encoding[pc]
            }
            print ""
        }

        if (missing_idx > 0) {
            print "Disassembly PCs missing from spike (first 20):"
            n = (missing_idx < 20 ? missing_idx : 20)
            for (i = 1; i <= n; i++) {
                pc = missing_pc[i]
                print "  PC 0x" pc " : dis=0x" dis_encoding[pc] " (" dis_mnemonic[pc] ")"
            }
            print ""
        }

        if (extra_idx > 0) {
            print "Spike PCs missing from disassembly (first 20):"
            n = (extra_idx < 20 ? extra_idx : 20)
            for (i = 1; i <= n; i++) {
                pc = extra_pc[i]
                print "  PC 0x" pc " : spike=0x" spike_encoding[pc]
            }
            print ""
        }
    }
    ' /dev/null > "$out_file"

    echo "Created: $out_file"
done

echo "Done. Reports are in $ANALYSIS_DIR"