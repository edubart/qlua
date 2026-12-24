-- methods of strings in regions ('strself': the metatable of strings leads to
-- a C function, a fact for all strings) and string.byte of one position
-- ('t2_sbyte').  Mutation points t2.str.*
local byte = string.byte
local short, long = "hello, World 0123", string.rep("abcdefghij", 20)

-- a loop region of its own for each kind of function
local function new (body)
  return load("local s, a, b, byte, f, z = ...\nlocal x, n = 0, 0\n" ..
              "for i = a, b do\n" .. body .. "\nend\nreturn x, n")
end
local bodies = {
  "x = (x * 31 + s:byte(i)) & 0xffffff",
  "x = (x * 31 + byte(s, i)) & 0xffffff",
  "x = (x * 31 + (s:byte(i) or 300)) & 0xffffff",
  "local c = s:byte(i); if c == 32 or c == 101 then n = n + 1 end; x = c or -1",
  "local c, d = s:byte(i), s:byte(-i); x = x ~ (c or 5) << 3 ~ (d or 7)",
  "x = x + select('#', s:byte(i))",                    -- open calls
  "x = x + math.max(1, byte(s, i) or 0)",
  "local c = s:byte(s:byte(i) - 96); x = x + (c or 1000)",
}
for k, body in ipairs(bodies) do
  local f = new(body)
  for _ = 1, 3 do
    for _, s in ipairs{short, long} do
      print(k, pcall(f, s, 1, #s, byte))
      print(k, pcall(f, s, -5, 5, byte))
      print(k, pcall(f, s, #s - 3, #s + 3, byte))
    end
    print(k, pcall(f, "", 1, 3, byte))
  end
  -- limits of the integers, and what is no string or no integer
  print(k, pcall(f, long, math.mininteger, math.mininteger + 60, byte))
  print(k, pcall(f, long, math.maxinteger - 60, math.maxinteger, byte))
  print(k, pcall(f, 12345, 1, 5, byte))
  print(k, pcall(f, long, 1.0, 60.0, byte))
  print(k, pcall(f, nil, 1, 60, byte))
end

-- the kind of the subject changes in a loop, through a table
do
  local obj = {byte = function (_, i) return i * 1000 end}
  local function f (t, n)
    local x = 0
    for i = 1, n do
      local s = t[i & 7]
      x = x * 3 + s:byte(2) & 0xffffff
    end
    return x
  end
  local t = {}
  for i = 0, 7 do t[i] = long end
  for _ = 1, 4 do print("kind", f(t, 200)) end
  t[5] = obj; print("kind", f(t, 200), f(t, 200))
  t[3] = short; print("kind", f(t, 200), f(t, 200))
  t[2] = 77; print("kind", pcall(f, t, 200))
  local function g (t, n)  -- called as a function: the argument
    local x = 0
    for i = 1, n do x = x * 3 + byte(t[i & 7], 1) & 0xffffff end
    return x
  end
  for i = 0, 7 do t[i] = long end
  for _ = 1, 4 do print("arg", g(t, 200)) end
  t[2] = 77; print("arg", g(t, 200), g(t, 200))
  t[2] = obj; print("arg", pcall(g, t, 200))
end

-- the method or the metatable changes in a loop, in C code (no other code
-- of the region sees it)
local mt = getmetatable("")
local index = mt.__index
local function nop () end
local function count (s, fs)  -- (deep enough to have the CallInfos)
  local r = {}
  for i = 1, #fs do
    fs[i]()
    r[i] = s:byte(1)
  end
  return table.concat(r, " ")
end
local function run (name, change, undo)
  local fs = {}
  for i = 1, 120 do fs[i] = nop end
  for _ = 1, 3 do count(short, fs) end
  fs[70] = change; fs[90] = undo
  print(name, pcall(count, short, fs))
  undo()
end
run("method", function () index.byte = function () return -1 end end,
    function () index.byte = byte end)
run("cfunction", function () index.byte = string.len end,
    function () index.byte = byte end)
run("table", function () mt.__index = {byte = function () return -2 end} end,
    function () mt.__index = index end)
run("function", function ()
      mt.__index = function () return function () return -3 end end
    end, function () mt.__index = index end)
run("larger", function () for i = 1, 40 do index["k" .. i] = i end end, nop)
run("smaller", function ()
      for i = 1, 40 do index["k" .. i] = nil end
      local t = {byte = function () return -4 end}
      mt.__index = t
    end, function () mt.__index = index end)
run("nomt", function () debug.setmetatable("", nil) end,
    function () debug.setmetatable("", mt) end)
run("newmt", function ()
      debug.setmetatable("", {__index = {byte = function () return -5 end}})
    end, function () debug.setmetatable("", mt) end)

-- ... and in the loop itself, by a store
do
  local other = function () return -6 end
  local function f (s, n, k)
    local x = 0
    for i = 1, n do
      x = x + s:byte(1)
      index.byte = i == k and other or byte
      x = x + s:byte(2)
    end
    index.byte = byte
    return x
  end
  for _ = 1, 3 do print("store", f(short, 100, 0), f(short, 100, 50)) end
end

-- other methods, and a local function named like the method
do
  local function f (s, n)
    local x = 0
    for i = 1, n do x = x + s:len() + #s:sub(i, i + 1) + #s:upper() end
    return x
  end
  for _ = 1, 3 do print("others", f(short, 100), f(long, 100)) end
  local function byte (s, i) return #s + i end
  local function g (s, n)
    local x = 0
    for i = 1, n do x = x + byte(s, i) end
    return x
  end
  for _ = 1, 3 do print("named", g(short, 100)) end
end

-- the string's slot is that of the method (SELF A == B)
do
  local function f (s, n)
    local x = ""
    for i = 1, n do
      x = (s .. i % 7):gsub("o", "0"):upper():sub(-9, -1)
    end
    return x
  end
  for _ = 1, 3 do print("chain", f(short, 100), f(short, 101)) end
end
