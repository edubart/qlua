-- Two tables that are filled the same way list their fields in the same order, also when a
-- field of the constructor is nil: it takes no place (luaJ_h_nilfield, 'newtpl',
-- 'vlatetpl').  Which names collide depends on the hash seed, so there are many.
local function order(t)
  local s = {}
  for k in next, t do s[#s + 1] = k end
  return table.concat(s, " ")
end

local bad = {}
function tab(o) return type(o) == 'table' and rawlen(o) == 0 and o end
local function try(name, make, k, ...)
  make = make:gsub("K", k)
  local f = assert(load("local n, x, G = ... for i = 1, n do local o = " ..
                        make:gsub("!(%w+)=([^;]*);", "o.%1 = %2 ") .. " G[i % 4 + 1] = o end"))
  local g = assert(load("local n, x, i = ... local o = " ..
                  make:gsub("!(%w+)=([^;]*);", "rawset(o, '%1', %2) ") .. " return o"))
  local h = assert(load("local n, x, i = ... local o = " ..  -- (without a loop: tier 1)
                        make:gsub("!(%w+)=([^;]*);", "o.%1 = %2 ") .. " return o"))
  for j = 1, select("#", ...) do
    local x, t = select(j, ...), {}
    f(40, x, t)
    for l = 1, 24 do
      if order(h(1, x, l)) ~= order(g(1, x, l)) then bad[name] = (bad[name] or 0) + 1 end
    end
    for l = 1, 4 do if order(t[l]) ~= order(g(1, x, l - 1)) then bad[name] = (bad[name] or 0) + 1 end end
  end
end

for k = 1, 25 do
  try("constant", "{aK = 1, bK = nil, cK = 2} !dK=i; !eK=i;", k, 1)
  try("constant late", "{aK = 1, gK = 7, zK = 2} !cK=nil; !fK=i;", k, 1)
  try("variable", "{aK = 1, bK = x, cK = i, dK = 3} !eK=i;", k, 1, nil, 2, nil)
  try("variable always", "{aK = 1, bK = x, cK = i, dK = 3} !eK=i;", k, nil, nil)
  try("taken away", "{aK = 1, bK = true, cK = i} !cK=nil; !fK=i; !gK=2; !bK=i;", k, 1, 1)
  try("last", "{aK = 1, bK = true, cK = x} !fK=i; !gK=2;", k, 1, nil, 1, nil)
  try("last always", "{aK = 1, bK = true, cK = i, dK = 2, eK = i, fK = x} !gK=i; !hK=2; !iK=3;",
      k, nil, nil)
  try("two", "{aK = x, bK = i, cK = x} !dK=i; !eK=i;", k, nil, 1, nil)
  try("eight", "{aK = 1, bK = x, cK = i, dK = 3, eK = x, fK = 1} !gK=i; !hK=1; !iK=2;", k,
      1, nil, nil)
  try("call", "{aK = 1, bK = string.match('a', x or 'b'), cK = i, dK = 3} !eK=i;", k,
      "a", nil, "a", nil)
  try("call always", "{aK = 1, bK = string.match('a', x or 'b'), cK = i, dK = 3} !eK=i;",
      k, nil, nil)
  try("C function", "{aK = 1, bK = io.type(x and io.stdout), cK = i, dK = 3} !eK=i;", k, "a", nil)
  try("table", "tab({}); !aK=1; !bK=x; !cK=i; o = {aK = 1, bK = tab(o) and x, cK = i, dK = 3} !eK=i;",
      k, nil, nil)
  try("late", "{aK = 1, bK = x, cK = i, dK = 3} !eK=i; !fK=1;", k, 1, 1, 1, 1, nil, nil)
end
for k = 1, 25 do  -- fields that not all get, or not in the same order
  try("skipped", "{aK = 1} if x then !bK=2; end !cK=3; !dK=4;", k, 1, 1, 1, 1, nil, nil)
  try("some", "{aK = 1} !bK=i; if i % 4 == 1 then !cK=i; end !dK=i;", k, 1, 1, 1)
  try("ways", "{aK = 1} if i % 2 == 1 then !bK=i; !cK=1; else !cK=i; !bK=1; end", k, 1, 1, 1)
end
do  -- a hook that comes between two fields leaves the rest to the interpreter (luaJ_halfmade)
  local function none() end
  local ways = {
    call = function() debug.sethook(none, "", 1000) return 1 end,
    nested = function() return (select(2, pcall(debug.sethook, none, "l"))) or 1 end,
    yield = coroutine.yield,  -- (set from outside then)
  }
  local meta = setmetatable({}, {__index = function() debug.sethook(none, "", 1000) return 1 end})
  local other = setmetatable({}, {__index = function() return 1 end})
  local function both(name, f, k, hook)
    local src = "local v, m, x, i = ... local o = {aK = 1, bK = " .. f .. ", cK = x, dK = i, eK = 3} o.fK = i return o"
    local g = assert(load((src:gsub("K", k))))
    local function make(v, m, set)
      local co = coroutine.create(function(i) return g(v, m, nil, i) end)
      local _, o = coroutine.resume(co, k)
      while coroutine.status(co) == "suspended" do
        if set then debug.sethook(co, none, "", 1000) end
        _, o = coroutine.resume(co, 1)
      end
      return order(o)
    end
    local want = order(assert(load((("local o = {aK = 1, bK = 1, cK = nil, dK = 1, eK = 3} o.fK = 1 return o"):gsub("K", k))))())
    for _ = 1, 8 do
      if make(hook, meta, true) ~= want or make(type, other) ~= want then bad[name] = (bad[name] or 0) + 1 end
    end
  end
  for k = 1, 25 do
    for name, f in pairs(ways) do both("hook, " .. name, "v(1)", k, f) end
    both("hook, __index", "m.x", k, type)
  end
end
for k, n in pairs(bad) do print("other order:", k, n) end

-- a store of nil to no field still asks for '__newindex'
do
  local seen = 0
  local mt = {__newindex = function (t, k, v) seen = seen + (v == nil and 1 or 100) end}
  local function f(o, n) for i = 1, n do o.none = nil end end
  f({}, 50) f(setmetatable({}, {}), 50)
  f(setmetatable({}, mt), 50)
  print(seen)
end
