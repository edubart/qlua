#!/usr/bin/env bash
# Build the fixed reference engines used by bench/run.sh.
#
#   bench/build-engines.sh [--force]
#
# 'stock' = unmodified upstream Lua 5.5 interpreter, built from the pinned
# commit STOCK_COMMIT with its own makefile (gcc -O2). It is the baseline every
# milestone is measured against, so it must never change.
set -euo pipefail

STOCK_COMMIT=febad3d2

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD="$ROOT/bench/.build"
SRC="$BUILD/stock-src"
BIN="$BUILD/lua-stock"

force=0
for arg in "$@"; do
  case "$arg" in
    --force) force=1 ;;
    -h|--help) sed -n '2,8p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "build-engines.sh: unknown argument '$arg'" >&2; exit 2 ;;
  esac
done

mkdir -p "$BUILD"

if [[ $force -eq 0 && -x "$BIN" && -f "$BUILD/lua-stock.commit" ]] &&
   [[ "$(cat "$BUILD/lua-stock.commit")" == "$STOCK_COMMIT" ]]; then
  echo "stock: already built (commit $STOCK_COMMIT), use --force to rebuild" >&2
else
  echo "stock: building from commit $STOCK_COMMIT in $SRC" >&2
  rm -rf "$SRC" "$BIN" "$BUILD/lua-stock.commit"
  mkdir -p "$SRC"
  git -C "$ROOT" archive "$STOCK_COMMIT" | tar -x -C "$SRC"
  make -C "$SRC" -j"$(nproc)" >"$BUILD/lua-stock.build.log" 2>&1 || {
    echo "stock: build FAILED, see $BUILD/lua-stock.build.log" >&2
    tail -n 30 "$BUILD/lua-stock.build.log" >&2
    exit 1
  }
  cp "$SRC/lua" "$BIN"
  echo "$STOCK_COMMIT" >"$BUILD/lua-stock.commit"
fi

"$BIN" -v >&2
echo "stock=$BIN"
