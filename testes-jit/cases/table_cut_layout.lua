-- a constructor whose last field is nil, after others that are nil: the new table then
-- has another layout than the one that its last field is cut from (t1.cut.lid)
local function make (keys)
  local names, fields = {}, {}
  for i, k in ipairs(keys) do
    names[i] = "v" .. i; fields[i] = k .. " = v" .. i
  end
  return load("local " .. table.concat(names, ",") .. " = ...; return {" ..
              table.concat(fields, ",") .. "}")
end

local bad = 0
for set = 1, 100 do
  local keys, n = {}, 3 + set % 4
  for i = 1, n do keys[i] = string.char(97 + (set * 7 + i * i) % 26) .. (set * 31 + i * 17) % 97 end
  local f = make(keys)
  for m = (1 << n) - 1, 0, -1 do
    local v, count = {}, 0
    for i = 1, n do if m >> (i - 1) & 1 == 1 then v[i] = i; count = count + 1 end end
    local t = f(table.unpack(v, 1, n))
    for i = 1, n do if t[keys[i]] ~= v[i] then bad = bad + 1 end end
    for i = 1, n do t[keys[i]] = i end
    for i = 1, n do if t[keys[i]] ~= i then bad = bad + 1 end end
    count = 0
    for _ in pairs(t) do count = count + 1; if count > n then break end end
    if count ~= n then bad = bad + 1 end
  end
end
print(bad)
