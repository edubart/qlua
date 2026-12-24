-- see t2_audit_ops.lua
local A = dofile((arg[0]:match(".*/") or "") .. "_audit.lua")
A.compare{"<", "<=", "==", "~=", ">", ">="}
A.unary()
