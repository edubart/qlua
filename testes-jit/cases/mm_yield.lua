-- metamethods that yield: what the operation gives after the resume, the
-- suspended coroutine seen from outside, errors after a resume, closing
local M = dofile((arg[0]:match(".*/") or "") .. "_mm.lua")
local hot, forms, make, str = M.hot, M.forms, M.make, M.str
local yield = coroutine.yield

local rets = {{}, {nil}, {false}, {0, "x"}, {"s"}, {true}}
for _, form in ipairs(forms) do
  local mt, n, at = {}, 0, 0
  local ismethod = form.name == "selfkey"
  local function id () return "method" end
  local kinds = {
    function (a, b) n = n + 1; if n >= at then local r = yield(n)
        if ismethod then return id end return r end return ismethod and id or n end,
    function (a, b) n = n + 1; if n >= at then return yield(n) end     -- tail call
        return ismethod and id or n end,
    function (...) n = n + 1; if n >= at then return yield(n), yield(-n) end
        return ismethod and id or n end,
  }
  local o = setmetatable({}, mt)
  local p = setmetatable({}, mt)
  for k, g in ipairs(kinds) do
    mt[form.ev] = g
    local f = make(form, o, p)
    hot(form.name .. "." .. k, function (it)
      n, at = 0, it > 10 and 3 or 100
      local out = {}
      local co = coroutine.create(f)
      local r = table.pack(coroutine.resume(co, 6))
      local i = 0
      while coroutine.status(co) ~= "dead" do
        out[#out + 1] = str(table.unpack(r, 2, r.n))
        i = i + 1
        if ismethod and k > 1 then r = table.pack(coroutine.resume(co, id))
        else r = table.pack(coroutine.resume(co, table.unpack(rets[i % #rets + 1]))) end
      end
      return table.concat(out, ","), str(table.unpack(r, 1, r.n))
    end, 20)
  end

  -- from outside while suspended: traceback, names, locals; then an error
  mt[form.ev] = function (a, b)
    n = n + 1
    if n == 3 then local got = yield("Y"); error("after " .. tostring(got), 2) end
    return ismethod and id or n
  end
  local f = make(form, o, p)
  hot(form.name .. " suspended", function ()
    n = 0
    local co = coroutine.create(f)
    local _, y = coroutine.resume(co, 6)
    local i = debug.getinfo(co, 1, "nlt")
    local s = tostring(i.name) .. "/" .. i.namewhat .. "/" .. i.currentline .. "\n"
    local j = 1
    while true do
      local name, v = debug.getlocal(co, 2, j)
      if not name then break end
      if name ~= "(temporary)" then s = s .. name .. "=" .. str(v) .. " " end
      j = j + 1
    end
    s = s .. (j - 1) .. " " .. debug.traceback(co)
    return s, coroutine.resume(co, 5)
  end, 12)
end

-- comparisons: the jump after the resume, in both senses and in loops
local mt = {}
local function cmp (a, b) return yield() end
mt.__lt, mt.__le, mt.__eq = cmp, cmp, cmp
local a, b = setmetatable({}, mt), setmetatable({}, mt)
local function conds ()
  local s = ""
  if a < b then s = s .. "1" else s = s .. "0" end
  if not (a < b) then s = s .. "1" else s = s .. "0" end
  if a <= 5 then s = s .. "1" end
  if 5 <= a then s = s .. "1" end
  if a == b then s = s .. "1" else s = s .. "0" end
  if a ~= b then s = s .. "1" else s = s .. "0" end
  local v, w = a < b, not (a > 1.0)
  local n = 0
  while a < b do n = n + 1; if n > 5 then break end end
  repeat n = n + 1 until a <= b or n > 20
  return s, v, w, n
end
for bits = 0, 15 do
  hot("jumps " .. bits, function ()
    local co = coroutine.create(conds)
    local r, i = table.pack(coroutine.resume(co)), 0
    while coroutine.status(co) ~= "dead" do
      local bit = (bits >> (i % 4)) & 1
      i = i + 1
      r = table.pack(coroutine.resume(co, bit == 1 and 0 or (i % 2 == 0 and nil)))
    end
    return i, table.unpack(r, 2, r.n)
  end, 20)
end

-- concatenation of several operands, yielding more than once
local C = {__concat = function (x, y)
  local s = (type(x) == "table" and "O" or x) .. "+" .. (type(y) == "table" and "O" or y)
  return yield(s)
end}
local c = setmetatable({}, C)
local function cat (n) return "a" .. n .. c .. "b" .. c .. 1.5 .. "z" .. c end
hot("concat", function ()
  local co = coroutine.wrap(function (n) return "end", cat(n) end)
  local s, r = {}, table.pack(co(3))
  while r[1] ~= "end" do s[#s + 1] = r[1]; r = table.pack(co("<" .. #s .. ">")) end
  return table.concat(s, " "), r[2]
end)
hot("concat object", function ()    -- the result of one step is an object
  local co = coroutine.wrap(function (n) return "end", cat(n) end)
  local s, r = {}, table.pack(co(3))
  while r[1] ~= "end" do s[#s + 1] = r[1]; r = table.pack(co(#s < 4 and c or "<" .. #s .. ">")) end
  return table.concat(s, " "), r[2]
end)

-- numbers in registers across a yield; a yield under pcall and in nested ones
local N = setmetatable({}, {
  __index = function (t, k) return yield(k) end,
  __add = function (x, y) return x.sum * y end,
  __mul = function (x, y) local ok, r = pcall(function () return x[y] end); return r end})
local function numbers (n)
  local s, t = 0, 0.5
  for i = 1, n do
    t = t * 0.5 + i
    s = s + N[i] * t
    if i % 3 == 0 then s = s + (N + i) + (N * i) end
  end
  return "end", s, t
end
hot("numbers", function (it)
  local co = coroutine.wrap(numbers)
  local r, s, t = co(9)
  local seen, i = "", 0
  while r ~= "end" do
    i = i + 1; seen = seen .. r .. " "
    r, s, t = co(it % 2 == 0 and i or i + 0.5)
  end
  return it % 2, seen, s, t
end, 8)

-- not allowed under a C function without a continuation
hot("sort", function ()
  return coroutine.wrap(function ()
    return pcall(table.sort, {a, b, a, b}) end)()
end)
hot("main", function () local r = a < b; return r end)

-- closing a coroutine suspended in a metamethod, with variables to be closed
hot("close", function ()
  local s = ""
  local function closer (n) return setmetatable({}, {__close = function (_, e)
    s = s .. n .. "(" .. tostring(e) .. ")" end}) end
  local o = setmetatable({}, {__add = function (x, y)
    local v <close> = closer("mm"); yield(y); return y end})
  local co = coroutine.create(function ()
    local w <close> = closer("caller")
    local s = 0
    for i = 1, 5 do s = s + (o + i) end
    return s
  end)
  coroutine.resume(co); coroutine.resume(co); coroutine.resume(co)
  local ok = coroutine.close(co)
  return ok, coroutine.status(co), s
end)
