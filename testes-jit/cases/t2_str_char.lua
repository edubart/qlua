-- string.sub(s, i, i) in regions ('lowchar', tr_schar): the interned string of
-- one character.  Mutation points t2.char.*, t2.sub.char
-- dead temporaries only show in a run without debug information, where a region
-- stores them (no slot has a name there)
local STRIPPED = debug.getinfo(1, "l").currentline < 0
local sub, char = string.sub, string.char
local all = {}
for i = 0, 255 do all[#all + 1] = char(i) end
all = table.concat(all)
local text = "local f = (a + b) * c -- text\n"

local function new (body)
  return load("local s, a, b, sub, keep = ...\nlocal n = 0\n" ..
              "for i = a, b do\n" .. body .. "\nend\nreturn n")
end
local bodies = {
  "keep[s:sub(i + 1, i + 1)] = i",               -- by tm_sub
  "local c = s:sub(i, i); if c == '(' then n = n + i elseif c == ' ' then n = n + 1 end",
  "local c = sub(s, i, i); n = n * 3 + #c + (keep[c] or 0) & 0xffffff",
  "keep[s:sub(i, i)] = i",
  "keep[#keep + 1] = s:sub(i, i):upper()",
  "local c = s:sub(i, i); n = n * 5 + (c:byte(1) or 9) & 0xffffff",
  "keep[i] = tostring(s:sub(i, i))",             -- an open call
  "keep[i] = s:sub(i > 5 and i or 1, i)",        -- others that look alike
  "local j = i + 1; keep[i] = s:sub(i, j)",
}
for k, body in ipairs(bodies) do
  local f = new(body)
  local function run (s, a, b)
    local keep = {}
    local r = table.pack(pcall(f, s, a, b, sub, keep))
    local ks = {}
    for x, y in pairs(keep) do ks[#ks + 1] = ("%q:%q"):format(x, y) end
    table.sort(ks)
    print(k, r[1], r[2], #ks, (table.concat(ks, " "):gsub("\\?\n", "$")))
  end
  for _ = 1, 3 do
    run(text, 1, #text)
    run(all, 1, 256)
    run(all, 40, 100)
    run(text, -8, #text + 5)
    run("", 1, 3)
  end
  run(text, math.mininteger, math.mininteger + 60)
  run(text, math.maxinteger - 60, math.maxinteger)
  run(1234567, 1, 7)
  run(text, 1.0, 40.0)
  run(nil, 1, 60)
end

-- characters that a collection has found dead but not yet freed, and that are
-- in use again; and strings of other lengths that begin with them
do
  local function f (s, n)
    local t = {}
    for i = 1, n do
      local c = s:sub(i, i)
      t[i] = c == s:sub(i + 0, i + 0) and c  -- (tm_sub)
    end
    return t
  end
  local function check (t)
    local bad = 0
    for i = 1, 256 do
      if #t[i] ~= 1 or t[i]:byte() ~= i - 1 then bad = bad + 1 end
    end
    return bad
  end
  local bad, old, many = 0, f(all, 256), {}
  for k = 1, 8 do
    for i = 0, 255 do for j = 1, 30 do many[#many + 1] = char(i, j, k) end end
    bad = bad + check(f(all, 256))
  end
  print("others", bad, #many, #old)
  old, many = nil
  local mode = collectgarbage("incremental")
  local ballast = {}
  for i = 1, 3000 do ballast[i] = {} end  -- (a cycle takes several steps)
  for r = 1, 40 do
    collectgarbage()
    local t = f(all, 256)
    t = nil
    local keep = {}  -- (the sweep begins with the last dead objects)
    for i = 1, r % 10 do collectgarbage("step", 0) end
    t = f(all, 256)
    collectgarbage(); collectgarbage()
    local junk = {}
    for i = 1, 300 do junk[i] = r .. "x" .. i end
    bad = bad + check(t)
  end
  collectgarbage(mode)
  print("collector", bad, #ballast)
end

-- a step of the collector that is due runs (a growing table makes no steps)
do
  local weak = setmetatable({}, {__mode = "v"})
  local function f (s, n)
    local t = {}
    collectgarbage()
    weak[1] = {}
    for i = 1, n do
      local j = i % 9 + 1  -- (all there: no slow path)
      t[i] = s:sub(j, j)
    end
    return weak[1] == nil
  end
  for _ = 1, 5 do print("steps", f(text, 200000)) end
end

-- what the C function leaves in the slot after its arguments
do
  local trig = setmetatable({}, {__index = function ()
    local r = {}
    for i = 1, 14 do
      local n, v = debug.getlocal(2, i)
      if not n then break end
      if (n ~= "(temporary)" or STRIPPED) then r[#r + 1] = type(v) == "string" and v or type(v) end
    end
    return table.concat(r, " ")
  end})
  local function f (s, n, g)
    local x
    for i = 1, n do
      do local a, b, c, d, e, f, g, h = "A", "B", "C", "D", "E", "F", "G", "H" end
      local c = s:sub(i, i)
      if i == n then x = g.x end
    end
    return x
  end
  collectgarbage("stop")
  for i = 1, 4 do print("dead", (f(text, 20 + i % 2, trig):gsub("\n", "$"))) end
  collectgarbage("restart")
end
