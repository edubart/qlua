-- string.sub / string.char intrinsics (ljit_s_intr.c): every argument
-- class through every selection shape ('s:sub', 'string.sub', local and
-- upvalue 'sub'), fallbacks (coercions, floats, errors, other callees
-- named 'sub'/'char', hooks).  The GC point of both is covered by
-- call_str_char_gcpoint.lua.
local case = dofile((arg and arg[0] or ""):match("^(.-)[^/]*$") .. "_harness.lua")
local mi, ma = math.mininteger, math.maxinteger
local S = {"", "a", "hello world", string.rep("xy", 30), "\0\1\255"}
local P = {0, 1, 2, -1, -2, 3, 5, 11, 12, 60, 61, -11, -12, -60, -61, 100, -100,
           mi, ma, mi + 1, ma - 1, 1.0, 2.5, -0.0, 0/0, 1e300, "2", "x", true}
local function show (ok, v)
  return tostring(ok) .. ":" .. tostring(math.type(v)) .. ":" .. type(v) .. ":" ..
         (type(v) == "string" and ("%q"):format(v) or tostring(v))
end
local sub = string.sub
local function viaup (s, i, j) local r = sub(s, i, j); return r end
local function viaup2 (s, i) local r = sub(s, i); return r end
case("sub-method", function (it)
  local out = {}
  if it > 2 and it < 59 then return "skip" end  -- first, compiled, last
  for _, s in ipairs(S) do
    for _, i in ipairs(P) do
      out[#out + 1] = show(pcall(function () local r = s:sub(i); return r end))
      for _, j in ipairs(P) do
        out[#out + 1] = show(pcall(function () local r = s:sub(i, j); return r end))
      end
    end
  end
  return #out, table.concat(out, ","):len(), out[17], out[200], out[999], out[#out]
end)
local Q = {0, 1, -1, 3, 12, -12, 61, -61, mi, ma, 2.0, "2", 0/0}
case("sub-all", function (it)
  if it > 2 and it < 59 then return "skip" end
  local out = {}
  for _, s in ipairs(S) do
    for _, i in ipairs(Q) do
      for _, j in ipairs(Q) do
        local a = show(pcall(function () local r = string.sub(s, i, j); return r end))
        local b = show(pcall(viaup, s, i, j))
        local c = show(pcall(function () local sub = string.sub; local r = sub(s, i, j); return r end))
        local d = show(pcall(viaup2, s, i))
        out[#out + 1] = a .. b .. c .. d
      end
    end
  end
  local h = 0
  for k = 1, #out do for c = 1, #out[k] do h = (h * 31 + out[k]:byte(c)) % 1000000007 end end
  return h
end)
case("sub-print", function (it)
  if it > 2 and it < 59 then return "skip" end
  local r = {}
  for _, s in ipairs{"hello", ""} do
    for _, i in ipairs{0, 1, -1, 3, 6, -6, mi, ma, 2.0, "3"} do
      for _, j in ipairs{0, 1, -1, 3, 6, -6, mi, ma, 2.0, "3"} do
        r[#r + 1] = show(pcall(string.sub, s, i, j)) .. "|" .. show(pcall(function () local r = s:sub(i, j); return r end))
      end
    end
  end
  return table.concat(r, " ")
end)
case("sub-errors", function (it)
  local r = {}
  for _, a in ipairs{{nil, 1}, {{}, 1}, {"abc", nil}, {"abc", {}}, {"abc", 1.5}, {"abc", 1, 2.5}, {"abc", 1, {}}, {12345, 2, 3}, {"abc", "1", "2"}} do
    local s, i, j = a[1], a[2], a[3]
    r[#r + 1] = select(2, pcall(function () local r = s:sub(i, j); return r end))
    r[#r + 1] = select(2, pcall(function () local r = string.sub(s, i, j); return r end))
    r[#r + 1] = select(2, pcall(function () local r = sub(s, i); return r end))
  end
  local ok, e = pcall(function () local r = ("x"):sub(); return r end)
  r[#r + 1] = e
  return table.concat(r, " / ")
end)
case("sub-other-callee", function (it)
  local obj = {sub = function (self, a, b) return "obj" .. a .. b end}
  local sub = function (a, b, c) return tostring(a) .. tostring(b) .. tostring(c) end
  local mt = setmetatable({}, {__index = {sub = function (s, a) return a * 2 end}})
  local char = function (x) return x + 1 end
  return obj:sub(1, 2), sub(1, 2, 3), mt:sub(21), char(41), sub("a", 1)
end)
-- a compiled Lua callee named 'sub'/'char' at an intrinsic CALL returns
-- through the CALL's return point (base = R[A] + 1), in a loop whose
-- locals live above and below the call's registers
local LS = {sub = function (self, a, b) return a * 10 + b end}
local function lsub (o, n)
  local acc, k2 = 0, 7
  for k = 1, n do
    local v = o:sub(k, k2)
    acc = acc + v + k2
  end
  return acc
end
local function lchar (n)
  local char = function (x) return x + 1 end
  local acc = 0
  for k = 1, n do acc = acc + char(k) * 2 end
  return acc
end
case("sub-lua-callee", function (it)
  return lsub(LS, it), lchar(it), LS:sub(it, 1)
end)
case("char", function (it)
  local r = {}
  local char = string.char
  -- (denormals: their bits read as an integer are in [0, 255])
  for _, c in ipairs{0, 65, 255, 256, -1, mi, ma, 65.0, 65.5, "66", "x", 0/0, -0.0, 0.0, 5e-324, 1e-322} do
    r[#r + 1] = show(pcall(function () local r = string.char(c); return r end))
    r[#r + 1] = show(pcall(function () local r = char(c); return r end))
  end
  r[#r + 1] = select(2, pcall(function () local r = string.char(); return r end))
  return table.concat(r, " ")
end)
case("sub-hook", function (it)
  local n = 0
  debug.sethook(function (ev) n = n + 1 end, "c")
  local s = "abcdef"
  local a, b = s:sub(2, 3), string.char(70)
  debug.sethook()
  return a, b, n
end)
