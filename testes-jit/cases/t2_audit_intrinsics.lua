local vals = {2^62.5, -2^62.5, 2^63, -2^63, 2^63 - 1024, -2^63 + 1024, -2^63 - 2048, 2^53 + 1, 0.5, -0.5,
  -0.0, 0.0, 1/0, -1/0, 0/0, 1e-310, -1e-310, 4.5, -4.5, 9007199254740993, math.mininteger, math.maxinteger, 3, -3, 0}
local function S(v) return (tostring(v):gsub("%-nan", "nan")) .. ":" .. tostring(math.type(v)) end
local srcs = {
  "local x = ... local r = 0 for i = 1, 5 do r = math.floor(x) end return r",
  "local x = ... local r = 0 for i = 1, 5 do r = math.ceil(x) end return r",
  "local x = ... local r = 0 for i = 1, 5 do r = math.floor(x) + i end return r",
  "local x = ... local r = 0.0 for i = 1, 5 do r = r + math.floor(x * 0.5) end return r",
  "local x = ... local r = 0 for i = 1, 5 do r = math.abs(x) end return r",
  "local x = ... local r = 0 for i = 1, 5 do r = math.abs(x) + 1 end return r",
  "local x = ... local r = 0 for i = 1, 5 do r = math.sqrt(x) end return r",
  "local x = ... local r = 0 for i = 1, 5 do r = math.sqrt(x) * i end return r",
  "local x = ... local t = {} for i = 1, 5 do t[math.floor(x)] = i end return next(t)",
  "local x = ... local t = {} for i = 1, 3 do t[x] = i t[x * 1] = i + 1 end local k, v = next(t) return k, v",
  "local x = ... local r = 0 for i = 1, 5 do r = math.tointeger(x) end return r",
  "local x = ... local r = 0 for i = 1, 5 do r = x // 1 | 0 end return r",
  "local x = ... local r = 0 for i = 1, 5 do r = math.fmod(x, 3) end return r",
  "local x = ... local r = 0 for i = 1, 5 do r = math.max(x, i) end return r",
  "local x = ... local r = 0 for i = 1, 5 do r = math.min(x, i * 0.5) end return r",
}
for _, src in ipairs(srcs) do
  for _, v in ipairs(vals) do
    local f = assert(load(src))
    local o = {}
    for r = 1, 4 do local ok, a, b = pcall(f, v) o[#o + 1] = tostring(ok) .. " " .. S(a) .. " " .. S(b) end
    print(S(v), src:sub(30, 70), table.concat(o, "|"))
  end
end
