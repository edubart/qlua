-- runtime: string-library fast paths (M5 runtime track).
-- 1. table.concat reads array-part strings directly when the buffer has
--    room (estimate pass sizes it once); everything else (numbers, hash
--    part, nil, __index, non-tables, finalizers that mutate the table)
--    takes the generic path.
-- 2. find/match/gmatch/gsub skip start positions where the first
--    single-char item (after up to 8 leading '(') cannot match; items
--    with '*', '?', '-', anchors, %b, %f, back-references and '$' at the
--    end are not filtered. Errors must be the same and raised at the
--    same call.
-- Expected output is that of the stock interpreter (the generic paths).
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")

local function errs(f, ...)
  local ok, e = pcall(f, ...)
  return tostring(ok) .. ":" .. tostring(e)
end

case("rt.concat.basic", function(i)
  local t = {}
  for k = 1, 300 do t[k] = string.rep(string.char(97 + k % 26), k % 7) end
  local a = table.concat(t)
  local b = table.concat(t, ", ", 5, 290)
  local c = table.concat(t, "", 300, 1)        -- empty range
  local d = table.concat({}, "x")
  return #a, a:sub(1, 30), #b, b:sub(-20), c, d, i % 2
end)

case("rt.concat.mixed", function(i)
  local t = {"a", 1, "b", 2.5, "c", -0.0, "d", math.mininteger, i}
  local h = {}
  h[1] = "x"; h[3] = "z"; h[2] = "y"        -- may live in the hash part
  local big = {}
  for k = 1, 2000 do big[k] = (k % 3 == 0) and k or ("w" .. k) end
  return table.concat(t, "|"), table.concat(h), #table.concat(big, ";"),
         table.concat(t, "-", 2, 4)
end)

case("rt.concat.errors", function(i)
  local holes = {"a", "b", nil, "d"}
  return errs(table.concat, holes, ",", 1, 4),
         errs(table.concat, {"a", {}, "c"}),
         errs(table.concat, {"a", true}, "", 1, 2),
         errs(table.concat, {"a"}, "", 1, 3),
         errs(table.concat, "abc"),
         errs(table.concat, {"a", "b"}, {}),
         errs(table.concat, {"a"}, "", math.maxinteger - 1, math.maxinteger)
end)

case("rt.concat.meta", function(i)
  local proxy = setmetatable({}, {__index = function(_, k) return "p" .. k end,
                                  __len = function() return 4 end})
  local partial = setmetatable({"r1", nil, "r3"},
                               {__index = function(_, k) return "M" .. k end})
  return table.concat(proxy, ","), table.concat(partial, ",", 1, 4)
end)

case("rt.concat.finalizer", function(i)
  -- a finalizer that shrinks the table while concat may grow its buffer
  local t = {}
  for k = 1, 3000 do t[k] = "item" .. (k % 10) end
  local ok, r = pcall(function()
    for _ = 1, 50 do setmetatable({}, {__gc = function()
      for k = #t, 2000, -1 do t[k] = nil end
    end}) end
    collectgarbage("step")
    return #table.concat(t, ",")
  end)
  return ok and (r > 0) or r
end)

local subj = "The quick, brown fox -- jumps over (the) lazy dog. 123 abc_def\0z\n"

case("rt.pat.find", function(i)
  local r = {}
  local pats = {"%a+", "[,.]", "x", "q%a*", "%d+", "[^%a%s]+", "(%a)(%a*)",
                "((%a))", ".", "z+", "%z", "[%]]", "o%f[%s]", "%s*", "x?",
                "(%a+)%s+%1", "o", "$", "g.$", "%(", "%b()", "()o", "x-",
                "[a-c]+", "[%a_]+", "[%c]", "%u", "%W+", "(((((((((%a)))))))))"}
  for _, p in ipairs(pats) do
    for init = -3, #subj + 2, 5 do
      r[#r + 1] = table.concat({tostring(string.find(subj, p, init))}, ",")
      local m = {string.match(subj, p, init)}
      r[#r + 1] = #m .. ":" .. tostring(m[1])
    end
  end
  return #r, table.concat(r, ";"):len(), table.concat(r, ";"):sub(1, 400)
end)

case("rt.pat.gmatch_gsub", function(i)
  local out = {}
  local pats = {"%a+", "[,.]", "o", "%d", "(%a)(%a*)", "[^%s]+", "%s",
                "%f[%a]%a+", "", "x*", "^T%a+", "^%a", "(o)", "%w+", "o+"}
  for _, p in ipairs(pats) do
    local n = 0
    for a, b in string.gmatch(subj, p) do
      n = n + 1; out[#out + 1] = tostring(a) .. tostring(b)
    end
    local s1, c1 = string.gsub(subj, p, "<%0>")
    local s2, c2 = string.gsub(subj, p, "#", 3)
    local s3, c3 = string.gsub(subj, p, function(x) return x:upper() end)
    local s4, c4 = string.gsub(subj, p, {o = "0", The = "A"})
    out[#out + 1] = table.concat({n, s1, c1, s2, c2, s3, c3, s4, c4}, "|")
  end
  -- gmatch with init and on an empty subject
  for w in string.gmatch(subj, "%a+", 30) do out[#out + 1] = w end
  for w in string.gmatch("", "%a+") do out[#out + 1] = w end
  out[#out + 1] = select(2, string.gsub("", "%a", "x"))
  out[#out + 1] = select(2, string.gsub("aaa", "a", "b", 0))
  local s = table.concat(out, "\n")
  return #s, s:sub(1, 300), s:sub(-300)
end)

case("rt.pat.errors", function(i)
  return errs(string.find, subj, "[a"),
         errs(string.find, "", "[a"),
         errs(string.find, subj, "(((([a"),
         errs(string.gsub, subj, "[a", "x"),
         errs(string.gsub, "", "[a", "x"),
         errs(string.gsub, subj, "[a", "x", 0),
         errs(string.gsub, subj, "%", "x"),
         errs(string.find, subj, "a%"),
         errs(string.match, subj, ")"),
         errs(string.find, subj, string.rep("(", 40) .. "a"),
         errs(function() for w in string.gmatch(subj, "[a") do end end),
         errs(function() for w in string.gmatch("", "[a") do end end),
         errs(string.gsub, subj, "(%a", "x"),
         errs(string.gsub, subj, "%a", "%2")
end)
