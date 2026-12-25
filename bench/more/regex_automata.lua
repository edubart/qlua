--@ other small=40
-- Regular expressions the textbook way: parse, build an NFA (Thompson), make it
-- a DFA (subset construction), minimise that, and run it over words. Every
-- answer is compared with a backtracking matcher made of continuations.

local words_per_regex = tonumber(arg and arg[1]) or 7500

local regexes = {
  "(a|b)*abb",
  "a(bc|cb)*d?",
  "(ab|ba|cc)+",
  "((a|b)(c|d))*",
  "(a|b)*a(a|b)(a|b)(a|b)",
  "(a?b?c?d?)(dcba|abcd)*",
  "d*(cd*cd*)*",
  "(b*ab*ab*a)*b*",
}

-- Syntax tree -------------------------------------------------------------------

local function parse(source)
  local pos = 1
  local alternatives

  local function peek() return source:sub(pos, pos) end

  local function atom()
    local c = peek()
    pos = pos + 1
    if c == "(" then
      local inner = alternatives()
      if peek() ~= ")" then error("expected ) in " .. source) end
      pos = pos + 1
      return inner
    end
    return { kind = "char", char = c }
  end

  local function repeated()
    local item = atom()
    while peek():find("^[*+?]") do
      item = { kind = peek(), item }
      pos = pos + 1
    end
    return item
  end

  local function sequence()
    local seq = { kind = "seq" }
    while peek():find("^[^|)]") do seq[#seq + 1] = repeated() end
    return seq
  end

  function alternatives()
    local alt = { kind = "alt", sequence() }
    while peek() == "|" do
      pos = pos + 1
      alt[#alt + 1] = sequence()
    end
    return #alt == 1 and alt[1] or alt
  end

  local tree = alternatives()
  if pos <= #source then error("junk at the end of " .. source) end
  return tree
end

-- NFA ---------------------------------------------------------------------------

local function build_nfa(tree)
  local states = {}
  local function state()
    local s = { id = #states + 1, empty = {} }
    states[s.id] = s
    return s
  end
  local function link(from, to) from.empty[#from.empty + 1] = to end

  local function build(t, from, to)
    if t.kind == "char" then
      from.char, from.next = t.char, to
    elseif t.kind == "seq" then
      for _, part in ipairs(t) do
        local middle = state()
        build(part, from, middle)
        from = state()
        link(middle, from)
      end
      link(from, to)
    elseif t.kind == "alt" then
      for _, option in ipairs(t) do
        local start = state()
        link(from, start)
        build(option, start, to)
      end
    else
      local first, last = state(), state()
      link(from, first)
      link(last, to)
      build(t[1], first, last)
      if t.kind ~= "+" then link(from, to) end
      if t.kind ~= "?" then link(last, first) end
    end
  end

  local start, accept = state(), state()
  build(tree, start, accept)
  return start, accept
end

-- DFA ---------------------------------------------------------------------------

local function closure(set)
  local seen, stack, ids = {}, {}, {}
  for _, s in ipairs(set) do
    if not seen[s] then
      seen[s] = true
      stack[#stack + 1] = s
    end
  end
  local members = {}
  while #stack > 0 do
    local s = table.remove(stack)
    members[#members + 1] = s
    for _, t in ipairs(s.empty) do
      if not seen[t] then
        seen[t] = true
        stack[#stack + 1] = t
      end
    end
  end
  table.sort(members, function(a, b) return a.id < b.id end)
  for i, s in ipairs(members) do ids[i] = s.id end
  return members, table.concat(ids, ",")
end

local alphabet = { "a", "b", "c", "d" }

local function build_dfa(start, accept)
  local states, by_key = {}, {}
  local function add(set)
    local members, key = closure(set)
    local state = by_key[key]
    if not state then
      state = { id = #states + 1, members = members, next = {}, accepting = false }
      for _, s in ipairs(members) do
        if s == accept then state.accepting = true end
      end
      by_key[key] = state
      states[state.id] = state
    end
    return state
  end
  add({ start })
  local done = 0
  while done < #states do
    done = done + 1
    local state = states[done]
    for _, c in ipairs(alphabet) do
      local reached = {}
      for _, s in ipairs(state.members) do
        if s.char == c then reached[#reached + 1] = s.next end
      end
      state.next[c] = add(reached)
    end
  end
  return states
end

-- Moore's algorithm: split the classes until the successors agree.
local function minimise(states)
  local class, count = {}, 0
  for _, s in ipairs(states) do class[s] = s.accepting and "yes" or "no" end
  while true do
    local names, new_class, new_count = {}, {}, 0
    for _, s in ipairs(states) do
      local signature = tostring(class[s])
      for _, c in ipairs(alphabet) do signature = signature .. " " .. class[s.next[c]] end
      if not names[signature] then
        new_count = new_count + 1
        names[signature] = new_count
      end
      new_class[s] = names[signature]
    end
    class = new_class
    if new_count == count then break end
    count = new_count
  end
  local small = {}
  for i = 1, count do small[i] = { next = {} } end
  for _, s in ipairs(states) do
    local target = small[class[s]]
    target.accepting = s.accepting
    for _, c in ipairs(alphabet) do target.next[c] = small[class[s.next[c]]] end
  end
  return small, small[class[states[1]]]
end

local function accepts(state, word)
  for c in word:gmatch(".") do state = state.next[c] end
  return state.accepting
end

-- The second method: a matcher is function(word, position, continuation) -----------

local function backtracker(t)
  if t.kind == "char" then
    return function(w, i, k) return w:sub(i, i) == t.char and k(i + 1) end
  elseif t.kind == "seq" then
    local whole = function(_, i, k) return k(i) end
    for index = #t, 1, -1 do
      local first, rest = backtracker(t[index]), whole
      whole = function(w, i, k)
        return first(w, i, function(j) return rest(w, j, k) end)
      end
    end
    return whole
  elseif t.kind == "alt" then
    local options = {}
    for i, option in ipairs(t) do options[i] = backtracker(option) end
    return function(w, i, k)
      for _, option in ipairs(options) do
        if option(w, i, k) then return true end
      end
      return false
    end
  end
  local item = backtracker(t[1])
  local function star(w, i, k)
    return k(i) or item(w, i, function(j) return j > i and star(w, j, k) end)
  end
  if t.kind == "*" then return star end
  if t.kind == "?" then
    return function(w, i, k) return item(w, i, k) or k(i) end
  end
  return function(w, i, k)
    return item(w, i, function(j) return star(w, j, k) end)
  end
end

local seed = 31337
local function random(k)
  seed = seed * 16807 % 2147483647
  return seed % k + 1
end

-- A random word of the language, sometimes spoilt by one wrong letter.
local function example(t, out)
  if t.kind == "char" then
    out[#out + 1] = t.char
  elseif t.kind == "seq" then
    for _, part in ipairs(t) do example(part, out) end
  elseif t.kind == "alt" then
    example(t[random(#t)], out)
  else
    local times = t.kind == "?" and random(2) - 1 or random(5) - 1
    if t.kind == "+" then times = times + 1 end
    for _ = 1, times do example(t[1], out) end
  end
  return out
end

for _, source in ipairs(regexes) do
  local tree = parse(source)
  local dfa = build_dfa(build_nfa(tree))
  local small, start = minimise(dfa)
  local slow = backtracker(tree)
  local matched, letters = 0, 0
  for i = 1, words_per_regex do
    local out = example(tree, {})
    if i % 2 == 0 and #out > 0 then out[random(#out)] = alphabet[random(4)] end
    local word = table.concat(out)
    local yes = accepts(start, word)
    local again = slow(word, 1, function(j) return j == #word + 1 end)
    if yes ~= again then error("matchers differ on " .. word .. " with " .. source) end
    if not yes and i % 2 == 1 then error("example does not match: " .. word) end
    if yes then
      matched = matched + 1
      letters = letters + #word
    end
  end
  print(string.format("%-26s dfa %2d minimal %2d matched %d letters %d",
    source, #dfa, #small, matched, letters))
end
