-- loops over 'pairs' beside errors, the end of both stacks, hooks set in the body,
-- yields, collections and other iterators at the same place
-- needs names
local function sum (t) local s, n = 0, 0; for k, v in pairs(t) do s = s + v; n = n + 1 end; return s, n end
local function keys (t) local r = {}; for k in pairs(t) do r[#r + 1] = tostring(k) end; table.sort(r); return table.concat(r, " ") end
local T = {1, 2, 3, x = 4, y = 5.5}
for i = 1, 300 do sum(T) end
print(sum(T)); print(keys(T))
-- clearing and invalid keys
local function clear (t) local c = 0; for k in pairs(t) do t[k] = nil; c = c + 1 end; return c end
for i = 1, 200 do local t = {}; for j = 1, 10 do t["k" .. j] = j; t[j] = j end; assert(clear(t) == 20 and next(t) == nil) end
local function bad (t, z) for k, v in next, t, z do return k, v end return "none" end
for i = 1, 100 do bad(T, nil) end
print(pcall(bad, T, "nokey")); print(pcall(bad, T, 0/0)); print(pcall(bad, T, 100)); print(pcall(bad, nil)); print(pcall(bad, 5))
print(xpcall(bad, debug.traceback, T, "nokey"))
print(pcall(bad, setmetatable({}, {__index = function () return 1 end}), nil))
-- four results
local function four (t) local r = {}; for k, v, a, b in next, t do r[#r + 1] = tostring(a) .. tostring(b) end; return table.concat(r) end
for i = 1, 100 do four(T) end print(four(T))
-- recursion through pairs up to the end of the stack
local function rec (t, d) for k, v in pairs(t) do local x, e = rec(t, d + 1); return x end return d end
local depth
local function rec2 (t, d) depth = d; for k, v in pairs(t) do rec2(t, d + 1) end end
local ok, e = pcall(rec2, {1}, 1); print(ok, e, depth)
local ok, e = pcall(rec2, {1}, 1); print(ok, (e:gsub("\n.*", "")), depth)
-- through C (metamethods, sort, gsub), C stack
local dd
local mt = {}; mt.__index = function (t, k) dd = k; for a, b in pairs(T) do local _ = t[k + 1]; break end return 1 end
print(pcall(function () return setmetatable({}, mt)[1] end)); print(dd)
local function g (n) dd = n; return (("x"):gsub("x", function () for k in pairs(T) do g(n + 1); break end return "y" end)) end
print(pcall(g, 1)); print(dd)
-- yields inside the body, and a hook installed in the body
local co = coroutine.wrap(function () local s = 0 for k, v in pairs(T) do s = s + coroutine.yield(v) end; return s end)
local v = co(); while true do local w = co(v); if w == 15.5 then print(w) break end v = w end
for _, m in ipairs{"c", "r", "l", "cr", "crl"} do
  local ev = {}
  local function body (t, on) for k, v in pairs(t) do if v == on then debug.sethook(function (e, l)
      local i = debug.getinfo(2, "nS"); ev[#ev + 1] = e .. tostring(l) .. tostring(i.name) .. i.what .. i.namewhat end, m) end
      local z = ("a" .. k):upper() end debug.sethook() end
  for i = 1, 100 do body(T, -1) end
  body(T, 2); print(#ev, table.concat(ev, ","))
end
-- gc in the traversal; weak table
local function wk (t) local n = 0 for k, v in pairs(t) do n = n + 1; if n % 10 == 0 then collectgarbage("step") end end return n end
for i = 1, 60 do local t = setmetatable({}, {__mode = i % 2 == 0 and "k" or "v"}); for j = 1, 100 do t[j] = j; t["s" .. j] = true end assert(wk(t) == 200) end
-- other iterators under the same site
local function it (f, s, c) local n = 0 for k, v in f, s, c do n = n + 1; if n > 50 then break end end return n end
for i = 1, 300 do it(next, T) end
print(it(next, T), it(function (s, c) if (c or 0) < 5 then return (c or 0) + 1 end end), it(string.gmatch("a b c", "%a")), pcall(it, {}, 1), it(rawlen and coroutine.wrap(function () coroutine.yield(1) end)))
print(pcall(it, next, "str")); print(pcall(it, print and next))
