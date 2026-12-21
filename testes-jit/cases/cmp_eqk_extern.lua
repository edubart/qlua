-- EQK, EQ and table lookups against external strings: a string made by
-- lua_pushexternalstring has the long variant even when it is short, and
-- it is still equal to the short string with the same contents.  The
-- EQK_s stencil compares interned pointers for short strings and must
-- take luaV_equalobj for long-variant ones.  External strings need the
-- test library T (ltests build: check.sh's diff-ltests step); without
-- it the case compares plain strings only.  Run by diff.sh
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")

local T = rawget(_G, "T")
local function ext (s)     -- external string with a copy of 's'
  if T then return T.externstr(s) else return s end
end

local long = string.rep("hello", 9)
local vals = { ext("hello"), ext("hellp"), ext(""), ext("n"), ext("hello\0"),
               "hello", long, ext(long), ext(string.rep("x", 50)) }

case("eqk.extern", function (it)
  local r = {}
  for i = 1, #vals do
    local v = vals[i]
    r[#r + 1] = (v == "hello" and "A" or "a") .. (v ~= "hello" and "B" or "b") ..
                (v == "" and "C" or "c") .. (v == "n" and "D" or "d") ..
                (v == long and "E" or "e")
    if v == "hello" then r[#r + 1] = "y" else r[#r + 1] = "n" end
  end
  return table.concat(r, " "), T ~= nil
end)

case("eq.extern_regs", function (it)
  local r = {}
  local h, e = "hello", ext("hello")
  for i = 1, #vals do
    local v = vals[i]
    r[#r + 1] = tostring(v == h) .. tostring(v == e) .. tostring(e == v)
  end
  return table.concat(r, " ")
end)

case("get.extern_key", function (it)
  local t = { hello = 1, n = 2, [""] = 3, [long] = 4 }
  local r = {}
  for i = 1, #vals do
    r[#r + 1] = tostring(t[vals[i]])
  end
  local u = {}
  u[ext("hello")] = it               -- normalized to the short key
  r[#r + 1] = tostring(u.hello) .. tostring(rawget(u, "hello"))
  return table.concat(r, " ")
end)
