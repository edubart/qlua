-- Library functions in the value compiler (ljit_r_vstr.h, luaJ_f_call): find, match,
-- gsub and concat through a call that changes nothing, tonumber of strings, items
-- added and taken at the end, several bytes, the larger of mixed numbers; results
-- that are nil on one way, errors, collections, metatables, long buffers.
local function text (n, words)
  local c, s, t = 0, 0, {}
  for i = 1, n do
    local w = words[i % #words + 1]
    local a, b = w:find("b+")
    if a then c = c + a * b else s = s + 1 end
    local m = w:match("^(%a)c")
    if m then t[#t + 1] = m end
    local g, k = w:gsub("a", "xy"); c = c + k + #g
    local x, _, z = w:byte(1, 3); c = c + x + z
    local q = tonumber(w); if q then c = c + q end
    c = c + tonumber("12") + math.max(i, 1.5) + math.min(c, 1e3) + math.max(1.5, i) + math.min(i, 2.0)
  end
  return c, s, #t, table.concat(t, ",", 1, math.min(#t, 5))
end
for _ = 1, 4 do print(text(200, {"abbc", "acd", "0x12", "bbb"})) end
print(text(50, {"1e2", " 7 ", "0x.8p1"}))
print(pcall(text, 50, {"abc", "a", "bc"})); print(pcall(text, 50, {"abc", 12, 345})); print(pcall(text, 50, {"abc", {}}))

local function stack (n, x)
  local st, s = {}, 0
  for i = 1, n do
    table.insert(st, i); table.insert(st, x)
    s = s + table.remove(st)
    if i % 3 == 0 then s = s + #table.concat(st, " ", #st > 4 and #st - 4 or 1) end
  end
  while #st > 0 do s = s + table.remove(st) end
  for i = 1, n do table.insert(st, "s" .. i) end
  while #st > 1 do local y = table.remove(st) s = s + #y end
  return s, st[1], table.remove(st), table.remove(st)
end
for _ = 1, 4 do print(stack(100, 7)) end
print(stack(60, 2.5)); print(pcall(stack, 60, {})); print(pcall(stack, 60, false))

-- items that are tables which the loop makes, and nowhere else
local function objs (n, k)
  local st, c = {}, 0
  for i = 1, n do
    table.insert(st, {i}); table.insert(st, {x = k, y = st})
    local v = table.remove(st) c = c + v.x + #v.y + (table.remove(st)[1] or 0)
    if i % 4 == 0 then local p = {k, i} table.insert(st, p) p[1] = p c = c + #table.concat({i, k}, ",") end
  end
  return c, #st, st[2][1] == st[2], st[3][2]
end
for _ = 1, 4 do print(objs(60, 7)) end
print(objs(60, 0.5))

-- the type of a result changes; a pattern that is wrong from some turn on
local function kinds (s, pats, n)
  local out, last = {}, nil
  for i = 1, n do
    local p = pats[i <= n // 2 and 1 or #pats]
    local m = s:match(p)
    last = m or last
    local v = m and #tostring(m) or -1
    out[#out + 1] = v
  end
  return table.concat(out, ","), last
end
for _ = 1, 4 do print(kinds("key = 42", {"%d+", "(%w+) ="}, 20)) end
print(kinds("key = 42", {"()=", "=()"}, 20)); print(kinds("key = 42", {"%d", "%u"}, 20))
print(pcall(kinds, "key = 42", {"%d", "(%d"}, 20)); print(pcall(kinds, "key", {"k", "%"}, 20))

-- values of concat and gsub that the fast call refuses
local function join (t, s, r, n)
  local h = 0
  for _ = 1, n do local j = table.concat(t, ", ") local g, k = s:gsub("%w", r) h = (h * 7 + #j + #g + k) % 1000003 end
  return h
end
local big = {} for i = 1, 400 do big[i] = "item " .. i end
for _ = 1, 3 do print(join({1, 2.5, "x"}, "a b c", "<%0>", 40)) end
print(join(big, ("no words; "):rep(300), "%0", 20))
print(join({}, "a b c", {a = "A", b = false}, 40), join({"x"}, "a b c", function (x) return x:rep(2) end, 40))
print(join(setmetatable({}, {__index = function (_, i) return i end, __len = function () return 4 end}), "a b", "", 40))
print(join({"x"}, "a b c", setmetatable({}, {__index = function (_, k) return k .. k end}), 40))
print(pcall(join, {1, {}, 3}, "a", "b", 10)); print(pcall(join, {1}, "a", "%2", 10)); print(pcall(join, {1}, "a", "b%", 10))

-- a buffer that gsub leaves open when it changes nothing, then one to be closed later
local plain = ("- "):rep(1200)
local function open (n) local c = 0 for i = 1, n do local g, k = plain:gsub("%w", "x") c = c + #g + k + i end return c end
local function closed (n)
  local log = 0
  for i = 1, n do local v <close> = setmetatable({}, {__close = function () log = log + i end}) end
  return log
end
for _ = 1, 3 do print(open(40), closed(10), #table.concat(big)) end

-- the collector gets its turn although the call does not collect
local gone = 0
local function garbage (n, plain)
  setmetatable({}, {__gc = function () gone = gone + 1 end})
  for _ = 1, n do local s = plain:gsub("-", "+") if gone > 0 then return #s end end
  return false
end
for _ = 1, 3 do gone = 0 print(garbage(20000, plain)) end
for _ = 1, 3 do gone = 0 print(garbage(200000, ("- "):rep(100))) end

-- a function of the program that such a call would run twice, as it fails
local count = 0
local function note (x) count = count + 1 if count % 25 == 0 then error("note", 0) end return x end
local noted = setmetatable({}, {__index = function (_, k) return note(k) end, __len = function () return 3 end})
local function notes (s, r, n) local c = 0 for _ = 1, n do local g = s:gsub("%w", r) c = c + #g end return c end
local function lists (t, n) local c = 0 for _ = 1, n do c = c + #table.concat(t, " ") end return c end
local id = function (x) return x end
for _ = 1, 3 do print(notes("a b", id, 40), pcall(notes, "a b", note, 40)) print(count) end
for _ = 1, 3 do print(notes("a b", {}, 40), pcall(notes, "a b", noted, 40)) print(count) end
for _ = 1, 3 do print(lists({1, 2}, 40), pcall(lists, noted, 40)) print(count) end

-- a loop over items that changes the items of a table which may be the same one
local function mark (a, b)
  local h = 0
  for i, v in ipairs(a) do h = h * 3 + v if i < 20 then b[i + 1] = i * 0.5 end end
  return h
end
local function nums () local t = {} for i = 1, 20 do t[i] = i end return t end
for i = 1, 6 do local t = nums() print(mark(nums(), nums()), i > 3 and mark(t, t)) end

-- the tables change between the runs: a metatable, a hash part, an own insert
local function push (t, n) for i = 1, n do table.insert(t, i) end return #t end
print(push({}, 50), push({}, 50), push({1, 2, 3}, 50))
print(pcall(push, setmetatable({}, {__newindex = function (t, k, v) rawset(t, k, v * 2) end}), 9))
local px = setmetatable({}, {__index = function (_, k) return k < 5 and k or nil end, __newindex = function () end, __len = function () return 4 end})
print(pcall(push, px, 9), rawlen(px))
local insert = table.insert
table.insert = function (t, v) t[#t + 1] = -v end
local o = {} print(push(o, 5), o[5]); table.insert = insert; o = {} print(push(o, 5), o[5])
local function pop (t, n) local s = 0 for _ = 1, n do local v = table.remove(t) s = s + (v or 100) end return s, #t end
for _ = 1, 3 do print(pop({1, 2, 3, 4}, 6)) print(pop({}, 3)) end
print(pop({1, 2.5, 3}, 3)); print(pcall(pop, {1, "x"}, 3)); print(pcall(pop, 5, 3)); print(pop({[0] = 7}, 3))

-- the larger and smaller of an integer and a float: which one, NaN, equal ones
local function ends (a, b, n) local x, y for _ = 1, n do x, y = math.max(a, b), math.min(a, b) end return x, y end
for _, v in ipairs{{1, 2.5}, {2.5, 1}, {1, 1.0}, {1.0, 1}, {1, 0/0}, {2^53, 2^53|0 + 1}, {math.maxinteger, 2^63}, {-1, -0.0}} do
  local x, y = ends(v[1], v[2], 20) print(x, math.type(x), y, math.type(y))
end
-- results as the values of an inlined function
local function word (s, p) return s:match(p) end
local function span (s, p) return s:find(p, 1, true) end
local function num (s) return tonumber(s) end
local function calls (n, s) local c = 0 for i = 1, n do local w = word(s, "%a+") local a, b = span(s, "=") c = c + #(w or "") + (a or 0) * (b or 0) + (num(s) or i) end return c end
for _ = 1, 3 do print(calls(30, "ab=1"), calls(30, "12"), calls(30, "=")) end

-- results that go to variables which are there already, and a test of the first
local function scan (src)
  local pos, n, out = 1, 0, {}
  while pos <= #src do
    local s, e, text = src:find("^%s+", pos)
    if not s then
      s, e, text = src:find("^(%d+)", pos)
      if s then n = n + tonumber(text)
      else
        s, e, text = src:find("^(%a+)", pos)
        if s then out[#out + 1] = text else e, out[#out + 1] = pos, src:sub(pos, pos) end
      end
    end
    pos = e + 1
  end
  return n, table.concat(out, ",")
end
for i = 1, 4 do print("scan", scan(("ab 12 + c%d * (7 - zz) "):format(i):rep(20))) end

-- new tables with a number of either type in a field and an item
local function numbers (src, list)
  local pos = 1
  while true do
    local s, e, text = src:find("([%d.]+)", pos)
    if not s then return list end
    list[#list + 1] = {at = s, value = tonumber(text), tonumber(text), text}
    pos = e + 1
  end
end
for i = 1, 4 do
  local sum = 0
  for j, v in ipairs(numbers(("1 2.5 7. 30 4 0.25 "):rep(i == 1 and 1 or 15), {})) do
    sum = sum + v.value * v[1]
    if j <= 6 then io.write(v.at, " ", v.value, " ", math.type(v.value), " ", v[1], " ", math.type(v[1]), " ", v[2], "\n") end
  end
  print(sum)
end
