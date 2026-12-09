#!/usr/bin/env bash
set -e

if [ "$#" -gt 0 ]; then
    FILES=("$@")
else
    FILES=(/ece552/ece552_p4/tests/c/*.c)
fi

cat << 'CRT' > /tmp/crt0.S
.option norvc
.section .text.init
.globl _start
_start:
    lui sp, 0x4
    addi sp, sp, -16
    jal ra, main
    ebreak
1:  j 1b
CRT

cat << 'LD' > /tmp/link.ld
ENTRY(_start)
SECTIONS {
    . = 0x00000000;
    .text : {
        *(.text.init)
        *(.text*)
    }
    .rodata : { *(.rodata*) }
    .data : { *(.data*) }
    .bss : { *(.bss*) *(COMMON) }
}
LD

for SRC in "${FILES[@]}"; do
    [ -e "$SRC" ] || continue
    NAME=$(basename "$SRC" .c)
    OUT="/ece552/ece552_p4/mem_files/${NAME}.mem"

    riscv64-unknown-elf-gcc -march=rv32i -mabi=ilp32 -O2 -fno-inline -nostdlib -nostartfiles \
        -T /tmp/link.ld /tmp/crt0.S "$SRC" -o /tmp/bench.elf
    riscv64-unknown-elf-objcopy -O binary /tmp/bench.elf /tmp/bench.bin

    python3 -c "
d = open('/tmp/bench.bin', 'rb').read()
pad = (4 - len(d) % 4) % 4
d += b'\x00' * pad
open('$OUT', 'w').write('\n'.join(' '.join(f'{b:02x}' for b in d[i:i+4]) + ' ' for i in range(0, len(d), 4)) + '\n')
"
    echo "Built $OUT ($(wc -l < "$OUT") words)"
done

rm -f /tmp/crt0.S /tmp/link.ld /tmp/bench.elf /tmp/bench.bin
