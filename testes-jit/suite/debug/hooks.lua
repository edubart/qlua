-- no hooks
-- debug.sethook: line, call, return and count events of ordinary code, hooks
-- set and removed in the middle, errors and yields around them.
local L = dofile "../_lib.lua"
local case, p, try = L.case, L.p, L.try
local function lines(f, ...)   -- the lines a function runs, relative to its first
  local r, base = {}, debug.getinfo(f, "S").linedefined
  local me = debug.getinfo(1, "S").short_src
  debug.sethook(function(_, l) local i = debug.getinfo(2, "Sf"); if i.func == f then r[#r + 1] = l - base end end, "l")
  local ok, e = pcall(f, ...)
  debug.sethook()
  return table.concat(r, " "), ok, ok and "" or e
end
local fs = {function(n)
    local s = 0
    for i = 1, n do
      s = s + i
      if i == 2 then
        s = s * 2
      else s = s - 1 end
    end
    return s
  end, function(n)
    local i = 0
    while i < n do i = i + 1 end
    repeat
      i = i - 1
      local j = i
    until j <= 0
    goto done
    i = 5
    ::done::
    return
      i,
      n
  end, function(n)
    local t = {
      a = n,
      b = {
        1,
        2 },
    }
    for k, v in ipairs(t.b) do
      t[k] = function()
        return v
      end
    end
    return t[1]() + t[2]
      ()
  end, function(n) local a <close> = setmetatable({}, {__close = function() end})
    for i = n, 1, -1 do if i % 2 == 0 then goto c end
      n = n + i
      ::c::
    end
    if n > 100 then
      error "big"
    end
    return n
  end, function(n) local x = n
    return x and x > 3 and
      "big" or
      "small" end}
for i, f in ipairs(fs) do for _, n in ipairs{0, 1, 3, 15} do print(i, n, lines(f, n)) end; f(3); f(3); print(i, "again", lines(f, 2)) end
-- calls and returns with names and transfers
local function events(mask, f, ...)
  local r = {}
  debug.sethook(function(e, l)
    local i = debug.getinfo(2, "nSr")
    if i.short_src == "[C]" and i.name == "sethook" then return end
    local v = {}
    if e == "return" and i.ntransfer > 0 then for k = i.ftransfer, i.ftransfer + math.min(i.ntransfer, 3) - 1 do v[#v + 1] = L.show(select(2, debug.getlocal(2, k))) end end
    r[#r + 1] = e .. ":" .. tostring(i.name) .. (l and "@" .. l or "") .. (e ~= "line" and "(" .. i.ntransfer .. (#v > 0 and "=" .. table.concat(v, ",") or "") .. ")" or "")
  end, mask)
  pcall(f, ...); debug.sethook()
  return table.concat(r, " ")
end
local function callee(a, b) return b, a end
local function tail(a) return callee(a, 1) end
local mt = setmetatable({}, {__add = function(a, b) return b end, __index = function(t, k) return k end, __len = function() return 3 end, __lt = function() return true end, __call = function(_, x) return x end, __concat = function() return "c" end})
local function work(n) local x = callee(1, 2); x = tail(5); x = ("abc"):upper(); x = mt + 1; x = mt.field; x = #mt; x = mt < mt; x = mt(7); x = mt .. "x"; for k, v in next, {10} do x = v end; x = math.max(1, 2); return x, n, nil end
for _ = 1, 3 do print(events("cr", work, 3)) end
print(events("c", function() local ok = pcall(error, "x"); local t = {3, 1, 2}; table.sort(t, function(a, b) return a < b end); ("x"):gsub("x", callee) end))
-- count: the number of instructions is the same in every mode
local function counted(k, f, ...) local n = 0; debug.sethook(function() n = n + 1 end, "", k); f(...); debug.sethook(); return n end
local function loop(n) local s = 0 for i = 1, n do s = s + i % 7; if s > 50 then s = s - 50 end end return s end
for _, k in ipairs{1, 2, 7, 100, 1000} do p(k, counted(k, loop, 100), counted(k, loop, 1000), counted(k, callee, 1), counted(k, string.rep, "x", 1000)) end
-- a hook that comes in the middle of a hot loop, changes a local, leaves by an error, removes itself
case("setin", function(i) local n, s = 0, 0 for k = 1, 60 do if k == 40 then debug.sethook(function() n = n + 1 end, "l") end s = s + k; if k == 50 then debug.sethook() end end return n > 10, s end)
case("change", function(i)
  local s, x = 0, 1
  local function h() local k = 1 while true do local n, v = debug.getlocal(2, k); if not n then break end if n == "x" then debug.setlocal(2, k, v + 0.5) end k = k + 1 end debug.sethook() end
  for k = 1, 50 do if k % 20 == 0 then debug.sethook(h, "", 3) end s = s + x end
  debug.sethook(); return x
end)
case("timeout", function(i) debug.sethook(function() error("timeout", 0) end, "", 5000); local ok, e = pcall(function() while true do end end); debug.sethook(); local ok2, e2 = pcall(function() debug.sethook(function() error "t2" end, "", 777); local s = 0 while true do s = s + 1 end end); debug.sethook(); return ok, e, ok2, (e2:gsub("^.-: ", "")) end)
case("once", function(i) local n = 0; debug.sethook(function(e, l) n = n + 1; debug.sethook() end, "crl"); local x = callee(1, 2); x = callee(x, x); return n, debug.gethook() end)
p(debug.gethook()); debug.sethook(print, "crl", 50); local f, m, c = debug.gethook(); debug.sethook(); p(f == print, m, c); try(debug.sethook, print); try(debug.sethook, 1, "l"); p(debug.gethook())
-- each coroutine has its own hook
case("coro", function(i)
  local n, m = 0, 0
  local co = coroutine.create(function(a) local s = 0; for k = 1, 10 do s = s + k; coroutine.yield(s) end return "end" end)
  debug.sethook(co, function() n = n + 1 end, "l"); for k = 1, 5 do coroutine.resume(co) end local n5 = n; debug.sethook(co); for k = 1, 3 do coroutine.resume(co) end
  return n5, n == n5, debug.gethook(co), select("#", debug.gethook())
end)
-- a hook inside metamethods, iterators, pcall and finalizer-free recursion
local function rec(n) if n == 0 then return 0 end return 1 + rec(n - 1) end
case("depth", function(i) local d, max = 0, 0; debug.sethook(function(e) if e == "return" then d = d - 1 else d = d + (e == "call" and 1 or 0); if d > max then max = d end end end, "cr"); rec(20); pcall(rec, 5); debug.sethook(); return max end)
