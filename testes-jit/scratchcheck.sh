#!/usr/bin/env bash
# testes-jit/scratchcheck.sh OBJDUMP REGISTER OBJ.o ... -- does every tier-2 stencil use
# the scratch register (JIT_SCRATCH of the machine's header, a regular expression with
# its other names) as I5 only: with a 5 in its name, and not after a call, which
# would have destroyed it?  (ljitgen checks this on x86-64 at every build.)  And are
# the stencils that call and go on those that the self-check knows (ckitem)?
d=$1 reg=$2; shift 2
"$d" -d --no-show-raw-insn "$@" | awk -v reg="[^a-z0-9]($reg)([^0-9a-z]|\$)" '
  /^[0-9a-f]+ <.*>:/ { name = $2; called = 0; n++; next }
  $0 ~ reg {
    used++
    if (name !~ /5/) { print "scratchcheck: " name " uses the register"; bad++ }
    else if (called) { print "scratchcheck: " name " uses the register after a call"; bad++ } }
  $2 ~ /^(call|bl|blr|jal|jalr)$/ && $0 !~ /jalr?[ \t]+zero/ {
    called = 1
    if (name !~ /_(t2_fcall[12]|tm_ipnext)_|_tr_deopt>|_t2_probe>/) { print "scratchcheck: " name " calls"; bad++ } }
  END { printf "scratchcheck: %d stencils, %d uses, %d errors\n", n, used, bad + (used == 0)
        exit bad || !used }'
