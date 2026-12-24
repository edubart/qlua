-- strings that differ in one byte are different strings, at every length and
-- place: enough of them at once that many share a place in the string table
for len = 1, 40 do
  local seen, n, keep = {}, 0, {}
  local fill = ("x"):rep(len)
  for at = 1, len do
    for b = 0, 255 do
      local s = fill:sub(1, at - 1) .. string.char(b) .. fill:sub(at + 1)
      if not seen[s] then seen[s] = 0; n = n + 1; keep[n] = s end
      seen[s] = seen[s] + 1
    end
  end
  assert(n == 255 * len + 1 and seen[fill] == len)
  for i = 1, n do assert(keep[i]:sub(1, -1) == keep[i]) end
end

-- the classes of patterns, by every byte as the letter of the class
local all = {}
for b = 0, 255 do all[b + 1] = string.char(b) end
all = table.concat(all)
local sum = 0
for b = 1, 255 do
  if not string.char(b):find("[bf%d]") then
    local _, n = all:gsub("%" .. string.char(b), "")
    local _, m = all:gsub("[%" .. string.char(b) .. "]", "")
    sum = (sum * 31 + n * 257 + m) % 1000003
  end
end
print(sum, ("AbC"):lower(), ("AbC"):upper())
