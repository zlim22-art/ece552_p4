#!/usr/bin/env bash
set -e

RTL_DIR="/ece552/ece552_p4/rtl"
TB_FILE="/ece552/ece552_p4/tb/tb.v"
MEM_DIR="/ece552/ece552_p4/mem_files"
WORK_DIR="/tmp/cpi_sim"
OUT_CSV="/ece552/ece552_p4/cpi_report.csv"

mkdir -p "$WORK_DIR"
cd "$WORK_DIR"

echo "Compiling RTL..."
iverilog -g2012 -o sim.vvp "$RTL_DIR"/*.v "$TB_FILE"

echo "Test,Cycles,Instructions,CPI" > "$OUT_CSV"
printf "%-28s %-10s %-14s %-10s\n" "Test" "Cycles" "Instructions" "CPI"
printf "%-28s %-10s %-14s %-10s\n" "----" "------" "------------" "---"

for mem in "$MEM_DIR"/*.mem; do
    name=$(basename "$mem" .mem)
    cp "$mem" "$WORK_DIR/program.mem"

    out=$(vvp sim.vvp)

    cyc=$(echo "$out" | awk '/Program halted after/ {print $4}')
    ins=$(echo "$out" | awk '/Total instructions retired:/ {print $4}')
    cpi=$(echo "$out" | awk '/CPI:/ {print $2}')

    printf "%-28s %-10s %-14s %-10s\n" "$name" "${cyc:-TIMEOUT}" "${ins:-0}" "${cpi:-N/A}"
    echo "$name,${cyc:-TIMEOUT},${ins:-0},${cpi:-N/A}" >> "$OUT_CSV"
done

echo ""
echo "Saved full report to $OUT_CSV"