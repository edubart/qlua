-- mm_savedpc.lua: savedpc during an arithmetic metamethod must be &MMBIN+1
-- (lvm.c:1563-1571 + luaV_finishOp lvm.c:868-871), not &ADD+1.
local mt = {__add = function(a, b) coroutine.yield("y"); return 42 end}
local o = setmetatable({}, mt)
local co = coroutine.wrap(function() local p = o; local r = o + p; return "done", r end)
local log = {}
for i = 1, 5 do local a, b = co(); log[#log+1] = tostring(a) .. ":" .. tostring(b); if a == "done" then break end end
print("yield-in-__add:", table.concat(log, " "))
local ok, tb = xpcall(function() local x = o + setmetatable({}, {__add = function() error("E") end}) end, debug.traceback)
local m2 = setmetatable({}, {__add = function() return debug.traceback("tb", 1) end})
print("traceback-name:", (select(1, m2 + m2)):match("in (metamethod '[%w_]+')") or "NO NAME")
