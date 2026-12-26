-- Strings in the value compiler (ljit_v_lib.c): length, bytes, characters, pieces,
-- their order and equality, what makes new ones, names of types; indices outside,
-- long and empty strings, a metatable of strings that changes.
local long, long2 = ("abcde"):rep(20), ("abcde"):rep(19) .. "abcde"
local function bytes (s, n)
  local h, c = 0, 0
  for i = 1, n do
    h = (h * 31 + s:byte(i) + s:byte(-1) + s:byte() + string.byte(s, 2) + #s + rawlen(s)) & 0xffffff
    if s:sub(i, i) == "a" then c = c + 1 end
    if s:sub(i, i) == s:sub(1, 1) then c = c + 100 end
  end
  return h, c
end
for _ = 1, 3 do print(bytes("banana split", 12)); print(bytes(long, 100)) end
print(pcall(bytes, "banana", 9)); print(pcall(bytes, "", 3)); print(pcall(bytes, "b", 0))
local function at (s, i, n) local h = 0 for _ = 1, n do h = h + (s:byte(i) or 7) i = i + 1 end return h end
print(at("banana", 1, 6), at("banana", 1, 6), at("banana", 1, 9), at("banana", 0, 9), at("banana", -2, 9))
local function sub (s, n)
  local t, h = "", 0
  for i = 1, n do
    t = s:sub(i, i + 3); h = h + #t
    t = s:sub(i - 4, -i); h = h * 3 + #t & 0xffff
    if s:sub(i) == "na" then h = h + 1 end
    if s:sub(i, i % 3 + 1) == "a" then h = h + 5 end
  end
  return t, h
end
for _ = 1, 3 do print(sub("bananabanana", 14)); print(sub(long, 90)) end
local function order (S, n)
  local a, b, c, d = 0, 0, 0, 0
  for i = 1, n do
    local x, y = S[i], S[n + 1 - i]
    if x < y then a = a + i end
    if x <= y then b = b + i end
    if x > y then c = c + i end
    if x == y then d = d + i end
    if x ~= long then d = d + 100 end
    if x == "ab" then d = d + 50 end  -- (one is short: no call)
    if x >= "b" then d = d * 2 & 0xffff end
  end
  return a, b, c, d
end
local S = {"b", "a", "", long, "ab", "a", long2, "abcde", "a\0b", "B"}
for _ = 1, 4 do print(order(S, 10)) end
S[5] = long; S[6] = ("abcde"):rep(20); print(order(S, 10)); print(pcall(order, {"a", 1, "b"}, 3))
local function make (n, f, b)
  local l, u = 0, ""
  for i = 1, n do
    u = "k" .. i .. ":" .. f .. "," .. i .. ";" .. -i  -- more than three
    l = l + #u + #("x" .. i) + #(i .. long)
    if u:upper():lower() == u and u:reverse():reverse() == u then l = l + 1 end
    if ("%d|%s|%.2f|%5d"):format(i, u, f, i):sub(1, 1) == "1" then l = l + 7 end
    if tostring(i) == "17" or tostring(f) == "2.5" then l = l + 3 end
    if tostring(b) == "false" then l = l + 1000 end
    l = l + #("ab"):rep(i & 3) + #("ab"):rep(i & 3, ",") + #tostring(u)
    b = not b
    f = f + 0.5
  end
  return l, u, f
end
for _ = 1, 3 do print(make(40, 1.0, true)) end
local function names (n, x, t)
  local c = 0
  for i = 1, n do
    if type(x) == "string" then c = c + 1 end
    if type(i) == "number" and math.type(i) == "integer" and math.type(i / 2) == "float" then c = c + 2 end
    if type(t) == "table" and type(nil) == "nil" and type(c == 3) == "boolean" and not math.type(x) then c = c + 4 end
    if type(print) == "function" then c = c + 8 end
    c = c + #assert(x) + #assert(x, "no") + #string.char(i) + string.char(i, 66):byte(2)
    if assert(c > 0) then c = c + 1 end
  end
  return c
end
for _ = 1, 3 do print(names(50, "s", {})) end
print(names(50, "", {})); print(pcall(names, 300, "s", {}))
local function no (n) local c = 0 for i = 1, n do assert(i < 30, "end") c = c + i end return c end
print(no(20)); print(pcall(no, 40)); print(no(29))
-- the metatable changes
local mt = getmetatable("")
mt.__tostring = function (s) return "T" .. #s end
print(make(9, 1.0, true))
mt.__tostring = nil; print(make(9, 1.0, true))
debug.setmetatable(true, {__tostring = function () return "B" end}); print(make(9, 1.0, true))
debug.setmetatable(true, nil); print(make(9, 1.0, true))
mt.__index = setmetatable({byte = function () return 1 end}, {__index = string}); print(bytes("banana", 6))
mt.__index = string; print(bytes("banana", 6))
debug.setmetatable("", {__index = {byte = string.byte, sub = function () return "a" end}})
print(bytes("banana", 6)); debug.setmetatable("", mt); print(bytes("banana", 6))
-- 'format' refuses large numbers: the floats at that exit (registers matter here)
local text, long2 = "the quick brown fox; 0123456789", ("0123456789"):rep(6)
local function refused (n)
  local h, c, b, j = 0, 0, true, 1
  local s1, s2, s3, s4 = text, "abcdefg", "n1", ("long1"):rep(11)
  local i1, i2, f1, f2 = 3, 4, 7.25, 5.25
  for i = 1, n do
    f1 = f1 + 1.25
    s4 = (text .. "," .. s4 .. ";" .. i):sub(-50)
    if i2 < i then end
    f1 = f1 * i
    if j < -1 then if "m" <= long2 then end end
    s1 = string.format("%.3f %g", f1, f2)
  end
  return h, c, b, s1, s2, s3, s4, i1, i2, f1, f2
end
for _ = 1, 3 do print(refused(18)) end
-- joined strings are collected
local function join (n) local s; for i = 1, n do s = i .. ":" .. i end return s end
for _ = 1, 3 do print(join(60000), collectgarbage("count") < 3000) end
