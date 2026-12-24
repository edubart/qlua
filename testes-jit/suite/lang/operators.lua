-- Every operator with every kind of operand: both in variables, the right one
-- a constant, the left one a constant, both constant (folded or not); each in a
-- loop, so that both tiers compile it.
local L = dofile "../_lib.lua"
local V = {"0", "1", "-1", "2", "3", "7", "-8", "63", "64", "127", "128", "255", "256", "65535", "0x7fffffff", "-0x80000000",
  "math.maxinteger", "math.mininteger", "0.0", "-0.0", "0.5", "-1.5", "2.0", "3.7", "1e15", "2^53", "2^63", "-(2^63)", "1e308",
  "math.huge", "-math.huge", "(0/0)", "'10'", "'0x10'", "'2.5'", "' 3 '", "'abc'", "''", "nil", "true"}
local BIN = {"+", "-", "*", "/", "//", "%", "^", "&", "|", "~", "<<", ">>", "..", "==", "~=", "<", "<=", ">", ">="}
local value = {}
for i, s in ipairs(V) do value[i] = load("return " .. s)() end

local function hash(h, s)
  for i = 1, #s do h = (h * 31 + s:byte(i)) & 0xffffffffffff end
  return h
end
local function clean(ok, r) return ok and L.show(r) or r:gsub("^[^:]*:%d+: ", "") end

for _, op in ipairs(BIN) do
  -- all pairs through one function, which sees every type
  local vv = load(("local a, b = ... local r for i = 1, 3 do r = a %s b end return r"):format(op), "=vv")
  local bb = load(("local a, b, x, y = ... for i = 1, 3 do if a %s b then x = i else y = i end end return x, y"):format(op), "=bb")
  for i, a in ipairs(V) do
    local out = {}
    for j, b in ipairs(V) do
      local r = clean(pcall(vv, value[i], value[j]))
      -- the same with constants
      local parts = {("local a, b = ... local r for i = 1, 3 do r = a %s (%s) end return r"):format(op, b),
                     ("local a, b = ... local r for i = 1, 3 do r = (%s) %s b end return r"):format(a, op),
                     ("return (%s) %s (%s)"):format(a, op, b)}
      if (i + j) % 3 ~= 0 then parts[3] = nil end   -- (fewer functions)
      if (i * 7 + j) % 4 ~= 0 then parts[2] = nil parts[3] = nil end
      for k, src in pairs(parts) do
        local r2 = clean(pcall(assert(load(src, "=c" .. k)), value[i], value[j]))
        r2 = r2:gsub(" %(constant [^)]*%)", ""):gsub(" %(field '%w+'%)", "")
        if r2 ~= r:gsub(" %(local '%w+'%)", "") and not r:find "local" then print("differs", op, a, b, k, r, r2) end
        out[#out + 1] = r2
      end
      out[#out + 1] = r
      if op:find "[<>=~]" and op ~= "<<" and op ~= ">>" and op ~= "~" then out[#out + 1] = clean(pcall(bb, value[i], value[j])) end
    end
    print(op, a, #out, hash(7, table.concat(out, "\n")), out[1], out[#out])
  end
end

-- a readable part of the same
for _, op in ipairs(BIN) do
  local f = load(("local a, b = ... local r for i = 1, 3 do r = a %s b end return r"):format(op), "=f")
  for _, p in ipairs{{7, 2}, {-7, 2}, {7, -2}, {7.5, 2}, {-7.5, 2}, {7, -2.5}, {5, 0}, {5.0, 0}, {-5, 0.0}, {math.mininteger, -1}, {1, math.huge},
      {-1, math.huge}, {1, -math.huge}, {"10", 3}, {3, "10"}, {"a", "b"}, {{}, 1}, {1, {}}, {nil, 1}, {print, "x"}, {2.5, 1}, {1, 64}, {1, -64}, {-1, 63}} do
    print(op, L.show(p[1], p[2]), clean(pcall(f, p[1], p[2])))
  end
end

for _, op in ipairs{"-", "~", "not ", "#"} do
  local f = load(("local a = ... local r for i = 1, 3 do r = %s a end return r"):format(op), "=u")
  for i, a in ipairs(V) do print(op, a, clean(pcall(f, value[i])), clean(pcall(load(("return %s (%s)"):format(op, a), "=k")))) end
end

-- and, or, not as values and as conditions
local function logic(a, b, c)
  local r = {}
  for i = 1, 3 do
    r[1] = a and b or c; r[2] = a or b and c; r[3] = not a == b; r[4] = not (a and b)
    r[5] = (a or b) and (b or c); r[6] = a and not b; r[7] = a ~= nil and b ~= false
    if a and (b or c) then r[8] = 1 elseif not a or not b then r[8] = 2 else r[8] = 3 end
    r[9] = (a == b) and 1 or 2
  end
  return L.show(table.unpack(r, 1, 9))
end
for _, a in ipairs{1, 2, 3, 4} do for _, b in ipairs{1, 2, 3, 4} do for _, c in ipairs{1, 2, 3, 4} do
  local v = {nil, false, 0, "s"}
  print(a, b, c, logic(v[a], v[b], v[c]))
end end end

-- precedence and associativity
L.p(2 ^ 3 ^ 2, -2 ^ 2, not 1 == 2, 1 .. 2 .. 3, 2 + 3 * 4 ^ 2 / 2, 1 << 2 + 1, 5 & 3 == 3 and 1, "a" .. 1 + 2 .. "b")
L.p(1 | 2 ~ 3 & 4 << 1, 7 // 2 * 2 + 7 % 2, -3 % 5, -(3 % 5), ~5 & 0xff, - -3, not not nil, #"abc" + 1, -"2" + 0, 2 ^ -1)
