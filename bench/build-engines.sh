#!/usr/bin/env bash
# Build two engines of bench/run.sh.
#
#   bench/build-engines.sh [--force]
#
# 'stats' = the release build of this tree, with -DLUAJ_STATS (ljit_t2.h): it
# prints what compiling costs.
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
    -h|--help) sed -n '2,11p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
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

# (CWARNS: any other variable would replace flags of the release)
hash="$(cd "$ROOT" && cat *.c *.h *.lua makefile rpmalloc/* | sha256sum)"
if [[ ! -x "$BUILD/lua-stats" || "$(cat "$BUILD/lua-stats.hash" 2>/dev/null)" != "$hash" ]]; then
  echo "stats: building" >&2
  rm -rf "$BUILD/stats-src"; mkdir "$BUILD/stats-src"
  (cd "$ROOT" && cp -pr *.c *.h *.lua makefile rpmalloc "$BUILD/stats-src/")
  taskset -c "${GATE_CPUS:-16-31}" make -C "$BUILD/stats-src" -j16 CWARNS=-DLUAJ_STATS >"$BUILD/lua-stats.build.log" 2>&1 || {
    tail -n 30 "$BUILD/lua-stats.build.log" >&2
    exit 1
  }
  cp "$BUILD/stats-src/lua" "$BUILD/lua-stats"
  echo "$hash" >"$BUILD/lua-stats.hash"
fi
"$BIN" -v >&2
echo "stock=$BIN"
