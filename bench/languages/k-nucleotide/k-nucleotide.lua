local function countAll(seq, k)
  local counts = {}
  for i = 1, #seq - k + 1 do
    local key = seq:sub(i, i + k - 1)
    counts[key] = (counts[key] or 0) + 1
  end
  return counts
end

local function writeFrequencies(seq, k)
  local entries = {}
  for key, count in pairs(countAll(seq, k)) do
    entries[#entries + 1] = { key = key, count = count }
  end
  table.sort(entries, function(a, b)
    if a.count ~= b.count then return a.count > b.count end
    return a.key < b.key
  end)
  for _, entry in ipairs(entries) do
    print(string.format("%s %.3f", entry.key, entry.count * 100.0 / (#seq - k + 1)))
  end
  print()
end

local function writeCount(seq, fragment)
  local counts = countAll(seq, #fragment)
  print(string.format("%d\t%s", counts[fragment] or 0, fragment))
end

local function readSequence()
  for line in io.lines() do
    if line:sub(1, 6) == ">THREE" then break end
  end
  local lines = {}
  for line in io.lines() do
    if line:sub(1, 1) == ">" then break end
    lines[#lines + 1] = line
  end
  return table.concat(lines):upper()
end

local seq = readSequence()
writeFrequencies(seq, 1)
writeFrequencies(seq, 2)
for _, fragment in ipairs { "GGT", "GGTA", "GGTATT", "GGTATTTTAATT", "GGTATTTTAATTTATAGT" } do
  writeCount(seq, fragment)
end
