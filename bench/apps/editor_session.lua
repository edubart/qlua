--@ other small=60
-- The core of a text editor with plugins: a line buffer with undo and redo, search and replace,
-- paragraph reflow, completion from a prefix tree, bracket matching. A scripted session edits a file.
-- N is the number of editing commands.
local N = tonumber(arg and arg[1]) or 6000

local state = 4242
local function rnd(m)
  state = (state * 16807) % 2147483647
  return (state % m) + 1
end

local WORDS = {
  "local", "function", "return", "value", "buffer", "line", "cursor", "table", "string", "editor",
  "plugin", "command", "undo", "redo", "match", "region", "select", "insert", "delete", "window",
  "syntax", "indent", "search", "replace", "format", "config", "keymap", "status", "render", "scroll",
}

local function sentence()
  local out = {}
  for i = 1, 3 + rnd(12) do out[i] = WORDS[rnd(#WORDS)] end
  if rnd(4) == 1 then out[#out] = "(" .. out[#out] .. " [" .. WORDS[rnd(#WORDS)] .. "])" end
  return table.concat(out, " ") .. (rnd(3) == 1 and "  " or "")
end

local buffer = { lines = {}, undo = {}, redo = {} }

-- every change is "replace count lines at row by these lines"; that is all undo needs
local function splice(row, count, new)
  local lines = buffer.lines
  local old = {}
  for i = 1, count do old[i] = lines[row + i - 1] end
  local shift = #new - count
  local total = #lines
  if shift > 0 then
    for i = total, row + count, -1 do lines[i + shift] = lines[i] end
  elseif shift < 0 then
    for i = row + count, total do lines[i + shift] = lines[i] end
    for i = total, total + shift + 1, -1 do lines[i] = nil end
  end
  for i = 1, #new do lines[row + i - 1] = new[i] end
  return { row = row, count = #new, lines = old }
end

local function edit(row, count, new)
  buffer.undo[#buffer.undo + 1] = splice(row, count, new)
  buffer.redo = {}
end

local function travel(from, to)
  local change = table.remove(from)
  if change then
    to[#to + 1] = splice(change.row, change.count, change.lines)
    return true
  end
  return false
end

local commands = {}

function commands.insert_line()
  edit(rnd(#buffer.lines + 1), 0, { sentence() })
end

function commands.delete_lines()
  if #buffer.lines < 40 then return commands.insert_line() end
  local count = rnd(3)
  edit(rnd(#buffer.lines - count), count, {})
end

function commands.type_word()
  local row = rnd(#buffer.lines)
  local line = buffer.lines[row]
  local col = rnd(#line + 1) - 1
  edit(row, 1, { line:sub(1, col) .. " " .. WORDS[rnd(#WORDS)] .. line:sub(col + 1) })
end

function commands.split_line()
  local row = rnd(#buffer.lines)
  local line = buffer.lines[row]
  local at = line:find(" ", math.floor(#line / 2) + 1, true)
  if at then edit(row, 1, { line:sub(1, at - 1), line:sub(at + 1) }) end
end

function commands.replace_all()
  local from, to = WORDS[rnd(#WORDS)], WORDS[rnd(#WORDS)]
  local first = rnd(math.max(1, #buffer.lines - 60))
  local new, hits = {}, 0
  for i = first, math.min(#buffer.lines, first + 59) do
    local text, k = buffer.lines[i]:gsub("%f[%a]" .. from .. "%f[%A]", to)
    new[#new + 1] = text
    hits = hits + k
  end
  if hits > 0 then edit(first, #new, new) end
  return hits
end

function commands.reflow()
  local row = rnd(math.max(1, #buffer.lines - 6))
  local words = {}
  for i = row, math.min(#buffer.lines, row + 5) do
    for w in buffer.lines[i]:gmatch("%S+") do words[#words + 1] = w end
  end
  local out, current = {}, ""
  for _, w in ipairs(words) do
    if current == "" then
      current = w
    elseif #current + 1 + #w <= 72 then
      current = current .. " " .. w
    else
      out[#out + 1] = current
      current = w
    end
  end
  out[#out + 1] = current
  edit(row, math.min(6, #buffer.lines - row + 1), out)
end

function commands.trim()
  local row = rnd(#buffer.lines)
  for i = row, math.min(#buffer.lines, row + 30) do
    local trimmed = buffer.lines[i]:gsub("%s+$", "")
    if trimmed ~= buffer.lines[i] then edit(i, 1, { trimmed }) end
  end
end

-- completion: a prefix tree of the words near the cursor, ranked by frequency
local function complete(prefix, first, last)
  local root = { kids = {}, count = 0 }
  for i = first, last do
    for word in buffer.lines[i]:gmatch("%a+") do
      local node = root
      for c in word:gmatch(".") do
        local kid = node.kids[c]
        if not kid then
          kid = { kids = {}, count = 0 }
          node.kids[c] = kid
        end
        node = kid
      end
      node.count = node.count + 1
    end
  end
  local node = root
  for i = 1, #prefix do
    node = node.kids[prefix:sub(i, i)]
    if not node then return {} end
  end
  local found = {}
  local function walk(at, word)
    if at.count > 0 then found[#found + 1] = { word = word, count = at.count } end
    for c, kid in pairs(at.kids) do walk(kid, word .. c) end
  end
  walk(node, prefix)
  table.sort(found, function(a, b)
    if a.count ~= b.count then return a.count > b.count end
    return a.word < b.word
  end)
  return found
end

local completions = 0
function commands.complete()
  local first = rnd(math.max(1, #buffer.lines - 40))
  local word = WORDS[rnd(#WORDS)]
  local found = complete(word:sub(1, rnd(2)), first, math.min(#buffer.lines, first + 39))
  if found[1] then completions = completions + found[1].count + #found end
end

local CLOSERS = { [")"] = "(", ["]"] = "[", ["}"] = "{" }
local function unbalanced()
  local bad = 0
  for _, line in ipairs(buffer.lines) do
    local stack = {}
    for bracket in line:gmatch("[%(%)%[%]{}]") do
      local open = CLOSERS[bracket]
      if not open then
        stack[#stack + 1] = bracket
      elseif stack[#stack] == open then
        stack[#stack] = nil
      else
        bad = bad + 1
      end
    end
    bad = bad + #stack
  end
  return bad
end

local function checksum()
  local h = 0
  for _, line in ipairs(buffer.lines) do
    for i = 1, #line do h = (h * 31 + line:byte(i)) % 1000000007 end
    h = (h * 31 + 10) % 1000000007
  end
  return h
end

for i = 1, 300 do buffer.lines[i] = sentence() end
local original = checksum()

local MENU = {
  "insert_line", "insert_line", "insert_line", "type_word", "type_word", "type_word", "split_line",
  "delete_lines", "replace_all", "reflow", "trim", "complete",
}
local used, brackets, undone = {}, 0, 0
for i = 1, N do
  local name = MENU[rnd(#MENU)]
  commands[name]()
  used[name] = (used[name] or 0) + 1
  if i % 97 == 0 then
    local before = checksum()
    local steps = 0
    for _ = 1, rnd(20) do
      if travel(buffer.undo, buffer.redo) then steps = steps + 1 end
    end
    for _ = 1, steps do travel(buffer.redo, buffer.undo) end
    if checksum() ~= before then error("redo did not restore the buffer") end
    undone = undone + steps
  end
  if i % 50 == 0 then brackets = brackets + unbalanced() end
end

local final, count, changes = checksum(), #buffer.lines, #buffer.undo
while travel(buffer.undo, buffer.redo) do end
if checksum() ~= original then error("undo did not restore the original") end
while travel(buffer.redo, buffer.undo) do end
if checksum() ~= final then error("redo did not restore the result") end

local names = {}
for name in pairs(used) do names[#names + 1] = name end
table.sort(names)
for i, name in ipairs(names) do names[i] = string.format("%s=%d", name, used[name]) end
print(table.concat(names, " "))
print(string.format("lines %d changes %d undone %d completions %d brackets %d", count, changes, undone, completions, brackets))
print(string.format("checksum %d original %d", final, original))
