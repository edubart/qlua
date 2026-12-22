-- an error (or a yielding metamethod) at every kind of instruction of a
-- function inlined in a loop, with to-be-closed variables and open upvalues
-- of the caller pending: what the handler, __close and the caller see
local yield, create, resume, status = coroutine.yield, coroutine.create, coroutine.resume, coroutine.status
local bodies = {
  "a + b", "a - 1", "3 * a", "a / b", "a % 3", "a // b", "a ~ b", "a & 7", "a << 1", "~a", "-a", "a .. b",
  "#a", "a.x", "a[1]", "a[b]", "a < b", "a < 3", "4 <= a", "a == b", "a(b)", "a:m(b)", "G.x.y", "up + a", "math.floor(a)",
}
local stats = {
  "a.x = b", "a[1] = b", "a[b] = 1", "G.x[a] = 1", "for i = 1, a do b = i end return b", "for i = a, 3 do b = i end return b",
  "for k in a do return k end", "local c <close> = a return b", "local t = {a}; t[a] = 1 return t[a]",
  "error(a, 0)", "error(b, 2)", "up = up + a return up", "assert(a == 0, b)", "local s = 0 for i = 1, 3 do s = s + a * i end return s",
}
local mt = {}
for _, e in ipairs{"add", "sub", "mul", "div", "mod", "idiv", "bxor", "band", "shl", "bnot", "unm", "concat", "len", "index", "lt", "le", "eq", "call", "newindex", "close"} do
  mt["__" .. e] = function(x, y) local r = yield(e); if r == 5 then error("mm " .. e, 0) end return r end
end
local src = [[
local G, yield = ...
local up = 1
local function leaf(a, b) %s end
return function(n, bad, at, log, good)
  local s, t, fs = 0, 0.5, nil
  local first <close> = setmetatable({}, {__close = function(_, e) log("close1", s, t, up, e) end})
  for i = 1, n do
    local v = i; local w = i * 2
    local c <close> = i %% 16 == 0 and setmetatable({}, {__close = function(_, e) s = s + 1; v = v + 1; log("close2", i, v, w, s, e) end}) or nil
    if i %% 9 == 0 then fs = function(d) v = v + d; s = s + 1; return v end end
    t = t * 0.5 + i; s = s + w; s = s ~ 3
    local a = good or i
    if i >= at and i %% 16 == 0 then a = bad end
    local r = leaf(a, 2)
    if r and r ~= true and math.type(r) then s = s + r // 1 | 0 end
    s = s + leafn(i, 1)
    if fs then s = s + fs(1) end
  end
  return s, t
end]]
src = src:gsub("local up = 1", "local up = 1 local function leafn(a, b) up = up + b & 255; return a * 2 + b end")
local function st(v) local t = type(v); if t == "table" or t == "function" then return t end return (tostring(v):gsub("0x%x+", "P")) end
for _, b in ipairs(bodies) do stats[#stats + 1] = "return " .. b end
local kinds = {nil, "x", {}, 2.5, setmetatable({}, mt), setmetatable({}, mt), function() error("called", 0) end}
-- a value that the body accepts, or none: the first of these
local goods = {false, setmetatable({x = 1, y = 2, 3, 4}, {__index = function() return 1 end, __call = function() return 5 end, __close = function() end}),
               function(s, c) if not c then return 1 end end, 0}
goods[2].m = goods[3]
for si, body in ipairs(stats) do
  local out = {}
  local good
  for i = 1, #goods do
    good = goods[i]
    if pcall(load(src:format(body), "=f")({x = {y = 1}}, yield), 40, 1, 99, function() end, good) then break end
  end
  for k = 1, 7 do
    local f = load(src:format(body), "=f")({x = {y = 1}, }, yield)
    local h = 0
    local function log(...)
      local t = table.pack(...); for i = 1, t.n do t[i] = st(t[i]) end
      local l = table.concat(t, ",")
      for i = 1, #l do h = (h * 31 + l:byte(i)) & 0xffffffff end
      out.last = l
    end
    for r = 1, 12 do pcall(f, 40, 1, 99, log, good) end      -- warm
    for r = 1, 3 do
      local co = create(function() return xpcall(f, function(e) log("h", e); return debug.traceback(st(e)) end, 60, kinds[k], 33, log, good) end)
      local x = nil
      for q = 1, 40 do
        local y = table.pack(resume(co, x))
        for i = 1, y.n do y[i] = st(y[i]) end
        log(table.unpack(y, 1, y.n))
        if status(co) == "dead" then break end
        x = k == 5 and q or 5
      end
    end
    out[#out + 1] = string.format("%08x", h)
  end
  print(body, table.concat(out, " "), (out.last:gsub("\n%s*", "|"):sub(1, 220)))
end
