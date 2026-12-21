-- Longest common subsequence and Levenshtein edit distance by dynamic
-- programming over pairs of generated strings, with full 2-D tables (rows
-- of tables). The LCS is reconstructed by backtracking through the table
-- and verified to be a subsequence of both inputs.

local N = tonumber(arg and arg[1]) or 32

local min = math.min

local seed = 31337
local function rand(n)
  seed = (seed * 16807) % 2147483647
  return seed % n
end

-- Strings over a small alphabet, with the second derived from the first by
-- random edits so that they are related (like two versions of a file).
local alphabet = "ACGT"
local function random_string(len)
  local t = {}
  for i = 1, len do
    local k = 1 + rand(#alphabet)
    t[i] = alphabet:sub(k, k)
  end
  return table.concat(t)
end

local function mutate(s)
  local t = {}
  for i = 1, #s do
    local r = rand(10)
    if r == 0 then
      -- deletion
    elseif r == 1 then
      local k = 1 + rand(#alphabet)
      t[#t + 1] = alphabet:sub(k, k)      -- substitution
    elseif r == 2 then
      t[#t + 1] = s:sub(i, i)
      local k = 1 + rand(#alphabet)
      t[#t + 1] = alphabet:sub(k, k)      -- insertion
    else
      t[#t + 1] = s:sub(i, i)
    end
  end
  return table.concat(t)
end

local function lcs(a, b)
  local n, m = #a, #b
  local L = {}
  for i = 0, n do
    local row = {}
    for j = 0, m do row[j] = 0 end
    L[i] = row
  end
  for i = 1, n do
    local ca = a:byte(i)
    local row, prev = L[i], L[i - 1]
    for j = 1, m do
      if ca == b:byte(j) then
        row[j] = prev[j - 1] + 1
      else
        local up, left = prev[j], row[j - 1]
        row[j] = (up >= left) and up or left
      end
    end
  end
  -- Backtrack to recover one LCS.
  local out = {}
  local i, j = n, m
  while i > 0 and j > 0 do
    if a:byte(i) == b:byte(j) then
      out[#out + 1] = a:sub(i, i)
      i, j = i - 1, j - 1
    elseif L[i - 1][j] >= L[i][j - 1] then
      i = i - 1
    else
      j = j - 1
    end
  end
  local chars = {}
  for k = #out, 1, -1 do chars[#chars + 1] = out[k] end
  return L[n][m], table.concat(chars)
end

local function edit_distance(a, b)
  local n, m = #a, #b
  local D = {}
  for i = 0, n do
    D[i] = { [0] = i }
  end
  for j = 1, m do D[0][j] = j end
  for i = 1, n do
    local ca = a:sub(i, i)
    local row, prev = D[i], D[i - 1]
    for j = 1, m do
      local cost = (ca == b:sub(j, j)) and 0 or 1
      row[j] = min(prev[j] + 1, row[j - 1] + 1, prev[j - 1] + cost)
    end
  end
  return D[n][m]
end

local function is_subsequence(sub, s)
  local pos = 1
  for k = 1, #sub do
    pos = s:find(sub:sub(k, k), pos, true)
    if not pos then return false end
    pos = pos + 1
  end
  return true
end

-- Known answers.
do
  local len, str = lcs("ABCBDAB", "BDCABA")
  if len ~= 4 or #str ~= 4 then error("lcs known answer") end
  if edit_distance("kitten", "sitting") ~= 3 then error("edit distance known answer") end
  if edit_distance("", "abc") ~= 3 or edit_distance("flaw", "lawn") ~= 2 then
    error("edit distance known answer 2")
  end
end

local total_lcs, total_dist, checksum = 0, 0, 0
for round = 1, N do
  local a = random_string(300 + rand(100))
  local b = mutate(a)
  local len, common = lcs(a, b)
  if #common ~= len or not is_subsequence(common, a) or not is_subsequence(common, b) then
    error("bad LCS")
  end
  local d = edit_distance(a, b)
  -- Sanity bounds relating the two measures.
  if d < math.abs(#a - #b) or d > #a + #b - 2 * len then error("bad distance") end
  total_lcs = total_lcs + len
  total_dist = total_dist + d
  for k = 1, #common, 7 do
    checksum = (checksum * 31 + common:byte(k)) % 1000000007
  end
end

print(string.format("lcs total_lcs=%d total_dist=%d checksum=%d", total_lcs, total_dist, checksum))
