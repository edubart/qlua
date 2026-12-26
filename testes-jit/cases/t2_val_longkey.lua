-- a constant key that is no short string (t2.val.getklong), of tables of two layouts
local L1 = {["a name of more than forty characters, no short string"] = 3}
local L2 = {x = 1, ["a name of more than forty characters, no short string"] = 4}
local function long (n, raw)
  local s = 0
  for i = 1, n do
    local t = i % 2 == 0 and L1 or L2
    s = s + (raw and rawget(t, "a name of more than forty characters, no short string") or
             t["a name of more than forty characters, no short string"])
  end
  return s
end
local function name (n)
  local s = 0
  for i = 1, n do
    s = s + (i % 2 == 0 and L1 or L2)["a name of more than forty characters, no short string"]
  end
  return s
end
for i = 1, 30 do long(60, true); long(60, false); name(60) end
print(long(60, true), long(60, false), name(60))
