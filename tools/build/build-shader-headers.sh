#!/usr/bin/env bash
# Compile DXMT's .metal airconv shaders to .air and embed them as C headers.
# The DXMT meson flow does this via its metalir/hexdump generators; the iOS
# static-library flow consumes the headers directly, so this step reproduces
# that generation with the same compiler, flags, and xxd embedding.
set -euo pipefail
ROOT="${ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
SRC="$ROOT/dxmt/src/airconv/shaders"
OUT="$ROOT/build/dxmt-ios/shader-headers"
SHADERS=(air_msad air_samplepos air_tessellation)

# Metal toolchain 32023 (Xcode 27) gave __metal_atomic_fetch_add_explicit a fifth
# memory-flags argument. Pass it when the toolchain defines it.
# Older toolchains (Xcode 26.x) define the macro but keep the 4-argument builtin,
# so probe the compiler before patching.
PROBE_DIR="$(mktemp -d)"
printf '#include <metal_stdlib>\nusing namespace metal;\nkernel void k(threadgroup atomic_int *c [[threadgroup(0)]]) { __metal_atomic_fetch_add_explicit(c, 1, int(memory_order_relaxed), __METAL_MEMORY_SCOPE_THREADGROUP__, __METAL_MEMORY_FLAGS_NONE__); }\n' > "$PROBE_DIR/p.metal"
if xcrun -sdk macosx metal -c "$PROBE_DIR/p.metal" -o "$PROBE_DIR/p.air" -std=metal3.1 --target=air64-apple-macos14.0 2>/dev/null; then
  ATOMIC_FIVE=1
else
  ATOMIC_FIVE=0
  echo "shader headers: toolchain uses the 4-argument atomic builtin"
fi
rm -rf "$PROBE_DIR"
[[ "$ATOMIC_FIVE" == 1 ]] && python3 - "$SRC/air_tessellation.metal" <<'PY'
import sys
from pathlib import Path
p = Path(sys.argv[1])
s = p.read_text()
old = "  return __metal_atomic_fetch_add_explicit(out_count, 1, int(memory_order_relaxed), __METAL_MEMORY_SCOPE_THREADGROUP__);\n"
if "__METAL_MEMORY_FLAGS_NONE__" not in s:
    if old not in s:
        raise SystemExit(f"expected atomic call not found in {p}")
    new = ("#ifdef __METAL_MEMORY_FLAGS_NONE__\n"
           + old.replace("__);", "__, __METAL_MEMORY_FLAGS_NONE__);")
           + "#else\n" + old + "#endif\n")
    p.write_text(s.replace(old, new, 1))
PY
true

for name in "${SHADERS[@]}"; do
  [[ -f "$SRC/$name.metal" ]] || { echo "ERROR: missing shader source $SRC/$name.metal (is the dxmt submodule checked out?)" >&2; exit 1; }
  echo "shader $name: compiling"
  mkdir -p "$OUT"
  xcrun -sdk macosx metal -o "$OUT/$name.air" -c "$SRC/$name.metal" \
    -std=metal3.1 --target=air64-apple-macos14.0
  xxd -n "$name" -i "$OUT/$name.air" "$OUT/$name.h"
done
