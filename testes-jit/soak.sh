#!/usr/bin/env bash
# testes-jit/soak.sh [MINUTES] -- generated programs with new seeds, one generator
# after the other, on CPU time that nobody else wants (SCHED_IDLE), so that no
# one waits for them.  Default 30 minutes, GATE_CPUS as in check.sh.  A seed that
# fails is run again alone; what fails twice is in .build/soak/FAILED, with the
# commit and the command to repeat it, and makes the exit status 1.
set -u; export FUZZ_NOTEMPS=1
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd); O=$HERE/.build/soak; mkdir -p "$O"
END=$((SECONDS + 60 * ${1:-30})) N=0 BAD=0
"$HERE/gate.sh" --build --config check > "$O/build.log" 2>&1 || { echo "soak: no build ($O/build.log)"; exit 2; }
cp "$HERE/.build/check/lua" "$O/lua"  # (the tree may change meanwhile)
C=$(git -C "$HERE" log -1 --format=%h); STOCK=$HERE/../bench/.build/lua-stock
# (its default CPUs are the E-cores: benchmarks run on the others)
GENS=(general $(cd "$HERE" && ls fuzzgen_*.lua | sed 's/fuzzgen_//; s/\.lua//'))
while [ $SECONDS -lt $END ]; do
  for g in $(shuf -e "${GENS[@]}"); do
    [ $SECONDS -lt $END ] || break
    b=$((RANDOM * 32768 + RANDOM + 100000)); a=(--lua "$O/lua" --stock "$STOCK" --mode "thr0,def,r$((RANDOM % 4))")
    [ $g = general ] || a+=(--gen $g)
    chrt -i 0 "$HERE/fuzz.sh" "${a[@]}" --seeds $b..$((b + 299)) --out "$O/$g" > "$O/$g.log" 2>&1; rc=$?
    N=$((N + 300)); [ $rc = 0 ] && continue
    s=$(sed -nE 's/^(DIFF|TIMEOUT|FAILED|GENFAIL) seed ([0-9]+).*/\2/p' "$O/$g.log" | sort -u); [ -n "$s" ] || s=none
    for i in $s; do
      [ $i != none ] && "$HERE/fuzz.sh" "${a[@]}" --seeds $i..$i --out "$O/again" > "$O/again.log" 2>&1 && continue
      BAD=$((BAD + 1)); echo "$C: fuzz.sh ${a[*]:4} --mode ${a[5]} --seeds $i..$i (log $O/$g.log)" | tee -a "$O/FAILED"
    done
  done
done
echo "soak: $N programs of ${#GENS[@]} generators on $C, $BAD failed"; [ $BAD = 0 ]
