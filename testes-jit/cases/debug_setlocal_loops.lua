-- debug.setlocal, from a callee, of every slot of a function whose loops are
-- compiled (its variables, control variables and loop states), at every turn,
-- with values of all sorts; then the loop goes on.  Not written, because stock
-- then reads a pointer that is none: a string or an object in the variable of
-- a numeric loop (FORLOOP changes the value and keeps the tag).
-- may crash: with lua_assert on, where stock itself does not allow it
collectgarbage("stop")
local function canon(v) local t = math.type(v); if t == "float" then return ("%.14g"):format(v) .. "f" end return (t or type(v) == "string" or v == nil or type(v) == "boolean") and tostring(v) or type(v) end
local tgt, turn, val, k
local calls = 0
local function X()
  calls = calls + 1
  if calls == turn then
    local n, old = debug.getlocal(2, k)
    if n and (n:sub(1, 1) ~= "(" or (n == "(for state)" and math.type(old) and math.type(val))) and not ((n == "i" or n == "a" or n == "b") and val and not math.type(val) and val ~= true) then debug.setlocal(2, k, val) end
  end
  if calls > 60 then error("many", 0) end
end
local function leaf(a, b) return a * 2 + b end
local F = {
 function(n, x, t) local s, z = 0, 0.25; for i = 1, n do s = s + i; X(); z = z * x + t[1]; s = s + leaf(i, 1); t[i & 3] = s end return s, z, t[1] end,
 function(n, x, t) local s = 0.5; for i = 1.0, n, 0.5 do s = s + i * x; X(); s = s - t[2] end return s, x end,
 function(n, x, t) local s = 0; for a = n, 1, -1 do local y = a * x; X(); s = s + y; for b = 1, 2 do s = s + b * a; X() end y = y + s end return s end,
 function(n, x, t) local s = 0; for a, b in ipairs(t) do s = s + a; X(); s = s + b * x end return s end,
 function(n, x, t) local s, i = 0, 0; while i < n do i = i + 1; X(); s = s + i * x; local c = function() return s end; s = c() + 1 end return s, i end,
 function(n, x, t) local s = 0; local o = {f = 1, g = x}; for a = 1, n do o.f = o.f + a; X(); s = s + o.f * o.g; local p = o; p.g = p.g + 1; X() end return s, o.f end,
}
local H = 0
local VALS = {3, 2.5, "7", "zz", true, {5, 6, f = 3, g = 2.5}, print, math.huge, math.maxinteger, -1, 0/0, false}
for fi, f in ipairs(F) do
  for i = 1, 100 do calls = 0; turn = 0; pcall(f, 6, 1.5, {[0] = 0, 1, 2, 3}) end
  for K = 1, 14 do for T = 1, 8 do for v = 1, #VALS + 1 do
    calls, turn, k, val = 0, T, K, VALS[v]
    local r = table.pack(pcall(f, 6, 1.5, {[0] = 0, 1, 2, 3}))
    for i = 1, r.n do r[i] = canon(r[i]) end
    local s = table.concat(r, " ")
    s = s .. calls
    for i = 1, #s do H = (H * 31 + s:byte(i)) & 0xffffffffffff end
  end print(fi, K, T, H) end end
end
