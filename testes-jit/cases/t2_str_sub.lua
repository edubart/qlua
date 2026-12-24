-- string.sub(s, i [, j]) in regions ('lowsub', tm_sub): any two integers as
-- positions, strings that exist and new ones, short and long, and what leaves
-- the region.  Mutation points t1.lib.str.*
local sub = string.sub
local text = ("The quick brown fox jumps over the lazy dog. "):rep(6)
local bodies = {
  "local c = s:sub(i, j); n = (n * 31 + #c + (c:byte(1) or 7)) & 0xffffff",
  "local c = sub(s, i); n = (n * 31 + #c) & 0xffffff; keep[c] = i",
  "keep[sub(s, i, i + k)] = (keep[sub(s, i, i + k)] or 0) + 1",
  "keep[i] = s:sub(k, i)",
  "keep[i] = s:sub(-i, -k)",
  -- floats that a call of the program has to preserve
  "f = f * 0.5 + i; g = g + f; local c = s:sub(i, j); g = g - #c; keep[c] = g",
}
local function digest (keep)
  local ks = {}
  for x, y in pairs(keep) do ks[#ks + 1] = tostring(x) .. "=" .. tostring(y) end
  table.sort(ks)
  local h = #ks
  for _, x in ipairs(ks) do
    for i = 1, #x do h = (h * 33 + x:byte(i)) & 0xffffffffff end
  end
  return h
end
for b, body in ipairs(bodies) do
  local f = load("local s, a, b, k, sub, keep = ...\nlocal n, f, g = 0, 0.0, 1.5\n" ..
    "for i = a, b do local j = i + k\n" .. body .. "\nend\nreturn n, f, g")
  local function run (s, a, e, k)
    local keep = {}
    local r = table.pack(pcall(f, s, a, e, k, sub, keep))
    print(b, r[1], r[2], r[3], r[4], digest(keep))
  end
  for _ = 1, 3 do
    run(text, 1, #text, 2)
    run(text, -20, 80, 11)
    run(text, 1, 200, 60)
    run("", -40, 40, 1)
  end
  run(text, 1, 100, -5)
  run(text, math.mininteger, math.mininteger + 50, 3)
  run(text, math.maxinteger - 50, math.maxinteger, 0)
  run(1234567, 1, 40, 2)
  run(text, 1, 40, 2.0)
  run(text, 1, 40, 2.5)
  run(text, 1, 40, "3")
end
-- collections that fall due, and dead strings in use again
do
  local function f (s, n)
    local t = {}
    for i = 1, n do
      local j = i % 200 + 1
      t[i & 1023] = s:sub(j, j + i % 50)
    end
    return t
  end
  for r = 1, 3 do print("gc", digest(f(text, 60000))) end
end
