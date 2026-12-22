-- arithmetic on edge operands (_audit.lua; in parts: each is slow under asan)
dofile((arg[0]:match(".*/") or "") .. "_audit.lua").arith{"/", "//", "%", "^", "+", "-"}
