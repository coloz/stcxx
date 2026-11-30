#!/bin/sh

set -eu

if test "$#" -ne 2; then
    echo "usage: $0 /path/to/sdas251 /path/to/sdld" >&2
    exit 2
fi

absolute_program()
{
    case $1 in
        /*) printf '%s\n' "$1" ;;
        *)
            program_dir=$(CDPATH= cd -- "$(dirname -- "$1")" && pwd)
            printf '%s/%s\n' "$program_dir" "$(basename -- "$1")"
            ;;
    esac
}

assembler=$(absolute_program "$1")
linker=$(absolute_program "$2")
test_dir=$(CDPATH= cd -- "$(dirname -- "$0")/link" && pwd)
work_dir=$(mktemp -d "${TMPDIR:-/tmp}/sdas251-link.XXXXXX")

cleanup()
{
    rm -rf "$work_dir"
}
trap cleanup 0 HUP INT TERM

cp "$test_dir/reloc-a.asm" "$work_dir/"
cp "$test_dir/reloc-b.asm" "$work_dir/"
cp "$test_dir/link.lk" "$work_dir/"

(
    cd "$work_dir"
    "$assembler" -plosg reloc-a.asm
    "$assembler" -plosg reloc-b.asm
    "$linker" -nf link.lk
)

awk '{sub(/\r$/, ""); print}' "$test_dir/linked.expected.ihx" > "$work_dir/expected.hex"
awk '{sub(/\r$/, ""); print}' "$work_dir/linked.ihx" > "$work_dir/actual.hex"
if ! cmp -s "$work_dir/expected.hex" "$work_dir/actual.hex"; then
    echo "24-bit relocation/Intel HEX mismatch" >&2
    diff -u "$test_dir/linked.expected.ihx" "$work_dir/linked.ihx" >&2 || true
    exit 1
fi

if ! grep -q '00FF0018  target' "$work_dir/linked.map"; then
    echo "linked target does not have the expected 24-bit address" >&2
    exit 1
fi

(
    cd "$work_dir"
    # The relocation fixture contains 25 bytes of code; an exact fit is valid.
    printf '%s\n' -r -M '-C 25' | cat - link.lk > fit.lk
    "$linker" -nf fit.lk
    sed 's/^-C 25$/-C 24/' fit.lk > overflow.lk
    if "$linker" -nf overflow.lk 2>overflow.err; then
        echo 'expected program Flash overflow' >&2
        exit 1
    fi
    for report in overflow.err linked.mem; do
        grep -Fq 'Program Flash (bytes): used 25, limit 24, excess 1.' "$report"
    done
    sed '/^-r$/d' fit.lk > placement.lk
    if "$linker" -nf placement.lk 2>placement.err; then
        echo 'expected code address overflow in 16-bit mode' >&2
        exit 1
    fi
    grep -Fq 'Last code address 0xff0018 exceeds maximum 0xffff.' placement.err
)
