#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

ENTRY="${1:-$PROJECT_DIR/examples/ui/counter_app.nim}"
OUT="${2:-$PROJECT_DIR/examples/ui/counter_app.wasm}"

if [[ ! -f "$ENTRY" ]]; then
  echo "entry file not found: $ENTRY" >&2
  exit 1
fi

supports_wasm_target() {
  local clang_bin="$1"
  "$clang_bin" --print-targets 2>/dev/null | grep -Eq '\bwasm(32|64)\b'
}

resolve_wasm_clang() {
  if [[ -n "${WASM_CLANG:-}" ]]; then
    if [[ -x "${WASM_CLANG}" ]] && supports_wasm_target "${WASM_CLANG}"; then
      echo "${WASM_CLANG}"
      return 0
    fi
    echo "WASM_CLANG is set but does not support wasm targets: ${WASM_CLANG}" >&2
    return 1
  fi

  local candidates=()
  if command -v clang >/dev/null 2>&1; then
    candidates+=("$(command -v clang)")
  fi

  if command -v brew >/dev/null 2>&1; then
    local llvm_prefix
    llvm_prefix="$(brew --prefix llvm 2>/dev/null || true)"
    if [[ -n "${llvm_prefix}" && -x "${llvm_prefix}/bin/clang" ]]; then
      candidates+=("${llvm_prefix}/bin/clang")
    fi
  fi

  if [[ -x "/opt/homebrew/opt/llvm/bin/clang" ]]; then
    candidates+=("/opt/homebrew/opt/llvm/bin/clang")
  fi
  if [[ -x "/usr/local/opt/llvm/bin/clang" ]]; then
    candidates+=("/usr/local/opt/llvm/bin/clang")
  fi

  local seen=""
  local candidate
  for candidate in "${candidates[@]}"; do
    if [[ " ${seen} " == *" ${candidate} "* ]]; then
      continue
    fi
    seen+=" ${candidate}"
    if supports_wasm_target "${candidate}"; then
      echo "${candidate}"
      return 0
    fi
  done

  return 1
}

resolve_wasi_sysroot() {
  if [[ -n "${WASI_SYSROOT:-}" && -d "${WASI_SYSROOT}" ]]; then
    echo "${WASI_SYSROOT}"
    return 0
  fi

  if command -v brew >/dev/null 2>&1; then
    local prefix
    prefix="$(brew --prefix wasi-libc 2>/dev/null || true)"
    if [[ -n "$prefix" && -d "$prefix/share/wasi-sysroot" ]]; then
      echo "$prefix/share/wasi-sysroot"
      return 0
    fi
  fi

  if [[ -d "/usr/share/wasi-sysroot" ]]; then
    echo "/usr/share/wasi-sysroot"
    return 0
  fi

  return 1
}

SYSROOT="$(resolve_wasi_sysroot || true)"
if [[ -z "$SYSROOT" ]]; then
  cat >&2 <<'EOF'
Unable to find a WASI sysroot.
Set WASI_SYSROOT or install wasi-libc.
Expected paths:
  - $(brew --prefix wasi-libc)/share/wasi-sysroot
  - /usr/share/wasi-sysroot
EOF
  exit 1
fi

WASM_CLANG="$(resolve_wasm_clang || true)"
if [[ -z "$WASM_CLANG" ]]; then
  cat >&2 <<'EOF'
Unable to find a wasm-capable clang compiler.
Install Homebrew llvm and ensure it is visible:
  brew install llvm lld
or set WASM_CLANG to an absolute clang path with wasm32 support.
EOF
  exit 1
fi
WASM_CLANG_DIR="$(cd "$(dirname "$WASM_CLANG")" && pwd)"
export PATH="$WASM_CLANG_DIR:$PATH"

WASM_COMPILER_RT_BUILTINS="${WASM_COMPILER_RT_BUILTINS:-$("$WASM_CLANG" --target=wasm32-unknown-unknown-wasm --print-libgcc-file-name 2>/dev/null || true)}"
if [[ ! -f "$WASM_COMPILER_RT_BUILTINS" ]]; then
  WASM_COMPILER_RT_BUILTINS="$(find /usr/lib/llvm-* -path '*/lib/wasi/libclang_rt.builtins-wasm32.a' -type f -print -quit 2>/dev/null || true)"
fi

# Homebrew LLVM may ship only Darwin builtins. Zig also provides compiler-rt
# source, which can supply the missing wasm intrinsics without a WASI runtime.
if [[ ! -f "$WASM_COMPILER_RT_BUILTINS" ]] && command -v zig >/dev/null 2>&1 && command -v brew >/dev/null 2>&1; then
  zig_prefix="$(brew --prefix zig 2>/dev/null || true)"
  if [[ -f "$zig_prefix/lib/zig/compiler_rt.zig" ]]; then
    rt_dir="${XDG_CACHE_HOME:-$HOME/.cache}/cps-web-ui/$(zig version)"
    mkdir -p "$rt_dir"
    WASM_COMPILER_RT_BUILTINS="$rt_dir/compiler-rt-wasm32.a"
    if [[ ! -s "$WASM_COMPILER_RT_BUILTINS" ]]; then
      zig build-lib "$zig_prefix/lib/zig/compiler_rt.zig" -target wasm32-freestanding \
        -O ReleaseSmall -femit-bin="$WASM_COMPILER_RT_BUILTINS.$$.a"
      mv "$WASM_COMPILER_RT_BUILTINS.$$.a" "$WASM_COMPILER_RT_BUILTINS"
    fi
  fi
fi

if ! command -v wasm-ld >/dev/null 2>&1; then
  echo "wasm-ld not found on PATH (install Homebrew package: lld)" >&2
  exit 1
fi

ENTRY_DIR="$(cd "$(dirname "$ENTRY")" && pwd)"
if [[ ! -f "$ENTRY_DIR/panicoverride.nim" ]]; then
  cat >&2 <<EOF
missing panicoverride.nim next to entry file:
  $ENTRY_DIR/panicoverride.nim
standalone wasm Nim builds require this file.
EOF
  exit 1
fi

mkdir -p "$(dirname "$OUT")"

echo "Building UI wasm (clang/lld):"
echo "  entry:   $ENTRY"
echo "  out:     $OUT"
echo "  sysroot: $SYSROOT"
echo "  clang:   $WASM_CLANG"

cd "$PROJECT_DIR"
WASI_SYSROOT="$SYSROOT" \
WASM_COMPILER_RT_BUILTINS="$WASM_COMPILER_RT_BUILTINS" \
  nim c -d:release -d:uiWasm --out:"$OUT" "$ENTRY"

if command -v wasm-opt >/dev/null 2>&1; then
  wasm_opt_features=(--enable-bulk-memory)
  if wasm-opt --help 2>&1 | grep -q -- '--enable-bulk-memory-opt'; then
    wasm_opt_features+=(--enable-bulk-memory-opt)
  fi
  wasm-opt "${wasm_opt_features[@]}" -O3 --vacuum "$OUT" -o "$OUT"
  echo "Applied wasm-opt optimization."
fi

if command -v wasm-validate >/dev/null 2>&1; then
  wasm-validate "$OUT"
fi

bash "$PROJECT_DIR/scripts/check_wasm_imports.sh" "$OUT"

echo "Done."
