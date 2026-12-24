-- see t2_audit_ops.lua
dofile((arg[0]:match(".*/") or "") .. "_audit.lua").arith{"*", "&", "|", "~", "<<", ">>"}
