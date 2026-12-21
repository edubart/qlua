local Y = coroutine.yield
local mt = {}
for _, e in ipairs{"add","sub","mul","div","mod","pow","unm","idiv","band","bor","bxor","shl","shr","bnot","concat","len"} do
  mt["__"..e] = function(a, b) local r = Y(e) return r end
end
mt.__lt = function(a, b) return Y("lt") end
mt.__le = function(a, b) return Y("le") end
mt.__eq = function(a, b) return Y("eq") end
mt.__index = function(t, k) return Y("index") end
mt.__newindex = function(t, k, v) Y("newindex") rawset(t, k, v) end
mt.__call = function(self, x) return Y("call") end
mt.__close = function(self, e) Y("close") end
local function O() return setmetatable({}, mt) end
local progs = {
  "local a, b = ... return a + b, a - 1, 2 * a, a / b, a % 3, a ^ 2, -a, a // b, a & 1, a | b, a ~ 3, a << 1, a >> b, ~a, a .. 'x', 'x' .. a .. 'y', #a",
  "local a, b = ... local r = 0 if a < b then r = r + 1 end if a <= b then r = r + 2 end if a == b then r = r + 4 end if a > 1 then r = r + 8 end if a >= 2.5 then r = r + 16 end if not (a == 'k') then r = r + 32 end return r",
  "local a, b = ... return a.x, a[1], a[b], a.y.z",
  "local a, b = ... a.x = 1 a[1] = 2 a[b] = 3 a.q = a.x return rawget(a, 'x')",
  "local a, b = ... local s = 0 for i = 1, 3 do s = s + (a + i) end return s",
  "local a, b = ... do local c <close> = a local d <close> = b end return 'closed'",
  "local a, b = ... return a(1), (pcall(a, 2))",
  "local a, b = ... local t = {} for i = 1, 3 do t[i] = a .. i end return table.concat(t, ',')",
  "local a, b = ... local ok, v = pcall(function() return a + b end) return ok, v",
  "local a, b = ... local s = 0 while a < b do s = s + 1 if s > 3 then break end end return s",
  "local a, b = ... for k, v in pairs(setmetatable({}, {__pairs = function() return function(_, k) if not k then return coroutine.yield('pairs'), 1 end end end})) do return k end",
}
for pi, src in ipairs(progs) do
  local f = assert(load(src))
  for rep = 1, 25 do
    local co = coroutine.wrap(function(...) return "done", f(...) end)
    local trace = {}
    local r = table.pack(pcall(co, O(), O()))
    local n = 0
    while r[1] and r[2] ~= "done" and n < 60 do
      trace[#trace+1] = tostring(r[2])
      n = n + 1
      local v = (n % 3 == 0) and 2 or (n % 3 == 1) and "s" or true
      r = table.pack(pcall(co, v))
    end
    for i = 1, r.n do r[i] = tostring(r[i]) end
    if rep == 1 or rep == 25 then print(pi, rep, table.concat(trace, " "), table.concat(r, " ", 1, r.n)) end
  end
end
-- close a coroutine suspended inside a compiled function with tbc vars
for rep = 1, 30 do
  local log = {}
  local co = coroutine.create(function()
    local a <close> = setmetatable({}, {__close = function(_, e) log[#log+1] = "a:" .. tostring(e) end})
    for i = 1, 10 do
      local b <close> = setmetatable({}, {__close = function(_, e) log[#log+1] = "b" .. i end})
      Y(i)
    end
  end)
  coroutine.resume(co) coroutine.resume(co)
  local ok, e = coroutine.close(co)
  if rep == 1 or rep == 30 then print(ok, e, table.concat(log, " ")) end
end
