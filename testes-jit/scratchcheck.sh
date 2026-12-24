#!/usr/bin/env bash
# testes-jit/scratchcheck.sh OBJDUMP REGISTER OBJ.o ... -- what ljitgen refuses on x86-64
# at every build ('badscratch', ljitgen_x86_64.lua), for the other machines: a tier-2
# stencil that uses the scratch register (JIT_SCRATCH of the machine's header, a regular
# expression with its other names) and has no integer 5 in its name; one that calls
# a function and is none of those the self-check knows; a use after the call.
d=$1 reg=$2; shift 2
"$d" -d --no-show-raw-insn "$@" | awk -v reg="[^a-z0-9]($reg)([^0-9a-z]|\$)" '
  function bad(what) { print "scratchcheck: " name " " what; nbad++ }
  function i5(s) {
    sub(/^t2_fcvt_[0-9]/, "", s)
    sub(/^tm_[a-z][gs]etf_[0-9]/, "", s)
    if (s ~ /^tm_[rx][gs]etf/) return 1
    return s ~ /_5/ && s !~ /^t[2m]_([ls][dmt]|[gs]etup)f_/ &&
           (s !~ /^t2_f/ || s ~ /^t2_(fcvtx|fcmpi|ftoi|ffloor|fceil|forloop)/) }
  /^[0-9a-f]+ <.*>:/ { name = $2; gsub(/^<jit_st_|>:$/, "", name); called = 0; n++; next }
  $0 ~ reg {
    used++
    if (!i5(name)) bad("uses the register")
    else if (called) bad("uses the register after a call") }
  $2 ~ /^(call|bl|blr|jal|jalr)$/ && $0 !~ /jalr?[ \t]+zero/ {
    called = 1
    if (name !~ /^(t2_fcall[12]_|tm_ipnext_|tr_deopt$|t2_probe$)/) bad("calls") }
  END { printf "scratchcheck: %d stencils, %d uses, %d errors\n", n, used, nbad + (used == 0)
        exit nbad || !used }'
