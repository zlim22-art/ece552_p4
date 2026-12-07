#!/usr/bin/env bash
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="${REPO_DIR:-$SCRIPT_DIR}"
MEM_DIR="${MEM_DIR:-$REPO_DIR/mem_files}"
OUT_DIR="${OUT_DIR:-$REPO_DIR/tag_reports}"
TB_FILE="${TB_FILE:-$REPO_DIR/tb/tb.v}"
WORK_BASE="/tmp/cpi_tag_bench"

if [ "$#" -gt 0 ]; then
    TAGS=("$@")
else
    TAGS=("base_no_optimizations" "finished-LRU")
fi

mkdir -p "$OUT_DIR" "$WORK_BASE"

# Collect all .mem files recursively (including basic_tests and advanced_tests)
mapfile -d '' MEM_FILES < <(find "$MEM_DIR" -type f -name "*.mem" -print0 | sort -z)

if [ "${#MEM_FILES[@]}" -eq 0 ]; then
    echo "Error: No .mem files found in $MEM_DIR" >&2
    exit 1
fi

for tag in "${TAGS[@]}"; do
    echo "=== Benchmarking tag: $tag ==="
    WT_DIR="$WORK_BASE/wt_$tag"
    SIM_DIR="$WORK_BASE/sim_$tag"
    CSV_FILE="$OUT_DIR/${tag}.csv"

    git -C "$REPO_DIR" worktree remove --force "$WT_DIR" 2>/dev/null || true
    rm -rf "$WT_DIR" "$SIM_DIR"
    mkdir -p "$SIM_DIR"

    git -C "$REPO_DIR" worktree add --detach "$WT_DIR" "$tag" >/dev/null

    (
        cd "$SIM_DIR"
        iverilog -g2012 -o sim.vvp "$WT_DIR/rtl"/*.v "$TB_FILE"

        echo "Test,Cycles,Instructions,CPI" > "$CSV_FILE"
        for mem in "${MEM_FILES[@]}"; do
            rel="${mem#"$MEM_DIR"/}"
            name="${rel%.mem}"
            cp "$mem" "$SIM_DIR/program.mem"

            out=$(vvp sim.vvp)
            cyc=$(echo "$out" | awk '/Program halted after/ {print $4}')
            ins=$(echo "$out" | awk '/Total instructions retired:/ {print $4}')
            cpi=$(echo "$out" | awk '/CPI:/ {print $2}')

            echo "$name,${cyc:-TIMEOUT},${ins:-0},${cpi:-N/A}" >> "$CSV_FILE"
        done
    )

    git -C "$REPO_DIR" worktree remove --force "$WT_DIR" >/dev/null
    rm -rf "$SIM_DIR"
done

python3 - "$OUT_DIR" "${TAGS[@]}" << 'EOF'
import csv, os, sys

out_dir = sys.argv[1]
tags = sys.argv[2:]

data = {}
tests = []
for tag in tags:
    path = os.path.join(out_dir, f"{tag}.csv")
    data[tag] = {}
    with open(path) as f:
        for row in csv.DictReader(f):
            t = row["Test"]
            if t not in tests:
                tests.append(t)
            data[tag][t] = (row["Cycles"], row["CPI"])

col_w = max(24, max((len(t) for t in tests), default=24) + 2)
header = f"{'Test':<{col_w}}" + "".join(f"{t + ' (Cyc / CPI)':<26}" for t in tags) + f"{'Delta CPI':<14}"
print("\n" + header)
print("-" * len(header))

summary_path = os.path.join(out_dir, "comparison_summary.csv")
with open(summary_path, "w", newline="") as sf:
    writer = csv.writer(sf)
    writer.writerow(["Test"] + [f"{t}_Cycles" for t in tags] + [f"{t}_CPI" for t in tags] + ["Delta_CPI"])

    for t in tests:
        line = f"{t:<{col_w}}"
        cycs, cpis = [], []
        for tag in tags:
            c, p = data[tag].get(t, ("N/A", "N/A"))
            line += f"{f'{c} / {p}':<26}"
            cycs.append(c)
            cpis.append(p)

        try:
            delta_str = f"{float(cpis[-1]) - float(cpis[0]):+.4f}"
        except ValueError:
            delta_str = "N/A"
        line += f"{delta_str:<14}"

        print(line)
        writer.writerow([t] + cycs + cpis + [delta_str])

print(f"\nSaved comparison to {summary_path}")
EOF