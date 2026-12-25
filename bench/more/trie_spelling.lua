--@ other small=120
-- Spelling suggestions. The dictionary is a trie; a misspelt word is looked up
-- by walking the trie with one row of the edit distance table per letter and
-- giving up on branches that are already too far away. Also prefix completion.

local n = tonumber(arg and arg[1]) or 3600

local seed = 7
local function rnd(k)
  seed = (seed * 16807) % 2147483647
  return seed % k + 1
end

local onsets = { "b", "br", "c", "ch", "d", "f", "g", "gr", "l", "m", "n", "p", "pl", "r", "s", "st", "t", "tr", "v" }
local vowels = { "a", "e", "i", "o", "u", "ea", "ou" }
local codas = { "", "", "", "n", "r", "s", "l", "nd", "ck" }

local function make_word()
  local s = ""
  for _ = 1, 1 + rnd(3) do
    s = s .. onsets[rnd(#onsets)] .. vowels[rnd(#vowels)] .. codas[rnd(#codas)]
  end
  return s
end

local function new_node()
  return { children = {}, letters = {}, below = 0 }
end

local function insert(root, word)
  local node = root
  for letter in word:gmatch(".") do
    node.below = node.below + 1
    local child = node.children[letter]
    if not child then
      child = new_node()
      node.children[letter] = child
      table.insert(node.letters, letter)
    end
    node = child
  end
  node.below = node.below + 1
  node.word = word
end

local function sort_letters(node)
  table.sort(node.letters)
  for _, letter in ipairs(node.letters) do sort_letters(node.children[letter]) end
end

local function complete(root, prefix, limit)
  local node = root
  for i = 1, #prefix do
    node = node.children[prefix:sub(i, i)]
    if not node then return {}, 0 end
  end
  local found = {}
  local function collect(t)
    if t.word then found[#found + 1] = t.word end
    for _, letter in ipairs(t.letters) do
      if #found >= limit then return end
      collect(t.children[letter])
    end
  end
  collect(node)
  return found, node.below
end

local function suggest(root, word, max)
  local found = {}
  local letters = {}
  for i = 1, #word do letters[i] = word:sub(i, i) end

  local function walk(node, letter, previous)
    local row = { previous[1] + 1 }
    local best = row[1]
    for i = 1, #letters do
      local cost = letters[i] == letter and 0 or 1
      local d = math.min(row[i] + 1, previous[i + 1] + 1, previous[i] + cost)
      row[i + 1] = d
      if d < best then best = d end
    end
    if node.word and row[#row] <= max then
      found[#found + 1] = { word = node.word, distance = row[#row] }
    end
    if best <= max then
      for _, l in ipairs(node.letters) do walk(node.children[l], l, row) end
    end
  end

  local first = {}
  for i = 0, #word do first[i + 1] = i end
  for _, l in ipairs(root.letters) do walk(root.children[l], l, first) end
  table.sort(found, function(a, b)
    if a.distance ~= b.distance then return a.distance < b.distance end
    return a.word < b.word
  end)
  return found
end

local function distance(a, b)
  local row = {}
  for j = 0, #b do row[j] = j end
  for i = 1, #a do
    local diagonal = row[0]
    row[0] = i
    for j = 1, #b do
      local above = row[j]
      local cost = a:byte(i) == b:byte(j) and 0 or 1
      row[j] = math.min(above + 1, row[j - 1] + 1, diagonal + cost)
      diagonal = above
    end
  end
  return row[#b]
end

local function misspell(word)
  local at = rnd(#word)
  local letter = string.char(96 + rnd(26))
  local kind = rnd(4)
  if kind == 1 then return word:sub(1, at - 1) .. word:sub(at + 1) end
  if kind == 2 then return word:sub(1, at) .. letter .. word:sub(at + 1) end
  if kind == 3 then return word:sub(1, at - 1) .. letter .. word:sub(at + 1) end
  return word:sub(1, at - 1) .. word:sub(at, at + 1):reverse() .. word:sub(at + 2)
end

local words, known = {}, {}
while #words < n do
  local w = make_word()
  if not known[w] then
    known[w] = true
    words[#words + 1] = w
  end
end

local root = new_node()
for _, w in ipairs(words) do insert(root, w) end
sort_letters(root)

local queries = math.floor(n / 20)
local suggestions, first_hits, hash = 0, 0, 0
for q = 1, queries do
  local word = words[rnd(n)]
  local typed = misspell(word)
  local found = suggest(root, typed, 2)
  suggestions = suggestions + #found
  if found[1] and found[1].word == word then first_hits = first_hits + 1 end
  local seen = false
  for i, s in ipairs(found) do
    if s.word == word then seen = true end
    hash = (hash * 31 + s.word:byte(-1) * i + s.distance) % 1000003
  end
  if not seen then error("the right word is missing for " .. typed) end
  if q % 50 == 0 then
    local count = 0
    for _, w in ipairs(words) do
      if distance(typed, w) <= 2 then count = count + 1 end
    end
    if count ~= #found then error("brute force finds other words for " .. typed) end
  end
end

local completed, weight = 0, 0
for _, w in ipairs(words) do
  local list, total = complete(root, w:sub(1, 4), 8)
  if #list ~= math.min(total, 8) then error("bad completion") end
  completed = completed + #list
  weight = weight + total
end

print(string.format("%d words, %d queries, %d suggestions, %d right at first", #words, queries, suggestions, first_hits))
print(string.format("hash %d, completions %d of %d", hash, completed, weight))
