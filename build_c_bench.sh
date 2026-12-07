#!/usr/bin/env bash
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ -d "$SCRIPT_DIR/tests" ]; then
    REPO_ROOT="$SCRIPT_DIR"
elif [ -d "$SCRIPT_DIR/../tests" ]; then
    REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
else
    REPO_ROOT="$(pwd)"
fi

C_DIR="${C_DIR:-$REPO_ROOT/tests/c}"
ASM_DIR="${ASM_DIR:-$REPO_ROOT/tests/asm}"
OUT_DIR="${OUT_DIR:-$REPO_ROOT/mem_files}"

mkdir -p "$OUT_DIR"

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

bin_to_mem() {
    local BIN_PATH="$1"
    local MEM_PATH="$2"
    python3 -c "
d = open('$BIN_PATH', 'rb').read()
pad = (4 - len(d) % 4) % 4
d += b'\x00' * pad
open('$MEM_PATH', 'w').write('\n'.join(' '.join(f'{b:02x}' for b in d[i:i+4]) + ' ' for i in range(0, len(d), 4)) + '\n')
"
    echo "Built $MEM_PATH ($(wc -l < "$MEM_PATH") words)"
}

compile_c() {
    local SRC="$1"
    local BASE_ROOT="$2"
    local REL="${SRC#"$BASE_ROOT"/}"
    local NAME="${REL%.c}"
    local OUT="${OUT_DIR}/${NAME}.mem"

    mkdir -p "$(dirname "$OUT")"

    riscv64-unknown-elf-gcc -march=rv32i -mabi=ilp32 -O2 -fno-inline -nostdlib -nostartfiles \
        -T /tmp/link.ld /tmp/crt0.S "$SRC" -o /tmp/bench.elf
    riscv64-unknown-elf-objcopy -O binary /tmp/bench.elf /tmp/bench.bin
    bin_to_mem /tmp/bench.bin "$OUT"
}

compile_asm() {
    local SRC="$1"
    local BASE_ROOT="$2"
    local REL="${SRC#"$BASE_ROOT"/}"
    local NAME="${REL%.*}"
    local OUT="${OUT_DIR}/${NAME}.mem"

    mkdir -p "$(dirname "$OUT")"

    riscv64-unknown-elf-gcc -x assembler-with-cpp -march=rv32i -mabi=ilp32 -nostdlib -nostartfiles \
        -T /tmp/link.ld "$SRC" -o /tmp/bench.elf
    riscv64-unknown-elf-objcopy -O binary /tmp/bench.elf /tmp/bench.bin
    bin_to_mem /tmp/bench.bin "$OUT"
}

COUNT=0

process_file() {
    local FILE="$1"
    local ROOT="$2"
    case "$FILE" in
        *.c)
            compile_c "$FILE" "$ROOT"
            COUNT=$((COUNT + 1))
            ;;
        *.asm|*.s|*.S)
            compile_asm "$FILE" "$ROOT"
            COUNT=$((COUNT + 1))
            ;;
    esac
}

if [ "$#" -gt 0 ]; then
    for ARG in "$@"; do
        if [ -d "$ARG" ]; then
            while IFS= read -r -d '' F; do
                process_file "$F" "$ARG"
            done < <(find "$ARG" -type f \( -name "*.c" -o -name "*.asm" -o -name "*.s" -o -name "*.S" \) -print0 | sort -z)
        elif [ -f "$ARG" ]; then
            process_file "$ARG" "$(dirname "$ARG")"
        else
            echo "Warning: path not found: $ARG" >&2
        fi
    done
else
    for DIR in "$C_DIR" "$ASM_DIR"; do
        if [ -d "$DIR" ]; then
            while IFS= read -r -d '' F; do
                process_file "$F" "$DIR"
            done < <(find "$DIR" -type f \( -name "*.c" -o -name "*.asm" -o -name "*.s" -o -name "*.S" \) -print0 | sort -z)
        fi
    done
fi

rm -f /tmp/crt0.S /tmp/link.ld /tmp/bench.elf /tmp/bench.bin

if [ "$COUNT" -eq 0 ]; then
    echo "No source files found. Checked C_DIR=$C_DIR and ASM_DIR=$ASM_DIR" >&2
    exit 1
fi

echo "Compiled $COUNT file(s) into $OUT_DIR"