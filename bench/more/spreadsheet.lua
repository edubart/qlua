--@ other small=40
-- A spreadsheet: formulas are parsed by recursive descent, cells are computed
-- on demand and memoised, and a change invalidates the cells that depend on it.
-- Errors such as #DIV/0! and #CYCLE! are thrown and caught cell by cell.

local rows = tonumber(arg and arg[1]) or 4000

local function cell_error(code)
  error({ code = code }, 0)
end

local functions = {
  SUM = function(...)
    local total = 0
    for i = 1, select("#", ...) do total = total + select(i, ...) end
    return total
  end,
  MAX = function(...) return math.max(...) end,
  MIN = function(...) return math.min(...) end,
  AVG = function(...)
    local total, count = 0, select("#", ...)
    for _, v in ipairs({ ... }) do total = total + v end
    return total / count
  end,
  IF = function(condition, yes, no)
    if condition ~= 0 then return yes end
    return no
  end,
  IFERROR = function(value) return value end,     -- see parse_call
}

-- Parser: text -> function(sheet) -> number, and the list of cells it needs ------

local function parse(text)
  local pos, needs = 1, {}
  local expression

  local function accept(pattern)
    local s, e, capture = text:find("^%s*(" .. pattern .. ")", pos)
    if s then
      pos = e + 1
      return capture
    end
  end

  local function expect(pattern)
    return accept(pattern) or cell_error("#SYNTAX!")
  end

  local function reference(name)
    needs[#needs + 1] = name
    return function(sheet) return sheet:value(name) end
  end

  local function call(name)
    local f = functions[name] or cell_error("#NAME?")
    local args = {}
    repeat
      local from, to = text:match("^%s*(%u%d+):(%u%d+)", pos)
      if from then
        accept("%u%d+:%u%d+")
        for column = from:byte(), to:byte() do
          for row = tonumber(from:sub(2)), tonumber(to:sub(2)) do
            args[#args + 1] = reference(string.char(column) .. string.format("%d", row))
          end
        end
      else
        args[#args + 1] = expression()
      end
    until not accept(",")
    expect("%)")
    if name == "IFERROR" then
      return function(sheet)
        local ok, value = pcall(args[1], sheet)
        if ok then return value end
        return args[2](sheet)
      end
    end
    return function(sheet)
      local values = {}
      for i, arg in ipairs(args) do values[i] = arg(sheet) end
      return f((table.unpack or unpack)(values))
    end
  end

  local function primary()
    local number = accept("%d+%.?%d*")
    if number then
      local value = tonumber(number)
      return function() return value end
    end
    if accept("%-") then
      local operand = primary()
      return function(sheet) return -operand(sheet) end
    end
    if accept("%(") then
      local inner = expression()
      expect("%)")
      return inner
    end
    local name = accept("%u+%f[(]")
    if name then
      expect("%(")
      return call(name)
    end
    return reference(expect("%u%d+"))
  end

  local operators = {
    ["+"] = function(a, b) return a + b end,
    ["-"] = function(a, b) return a - b end,
    ["*"] = function(a, b) return a * b end,
    ["/"] = function(a, b)
      if b == 0 then cell_error("#DIV/0!") end
      return a / b
    end,
    [">"] = function(a, b) return a > b and 1 or 0 end,
  }

  local function binary(pattern, operand)
    return function()
      local left = operand()
      local symbol = accept(pattern)
      while symbol do
        local a, b, op = left, operand(), operators[symbol]
        left = function(sheet) return op(a(sheet), b(sheet)) end
        symbol = accept(pattern)
      end
      return left
    end
  end

  expression = binary(">", binary("[+-]", binary("[*/]", primary)))
  local compiled = expression()
  if not text:find("^%s*$", pos) then cell_error("#SYNTAX!") end
  return compiled, needs
end

-- Sheet ---------------------------------------------------------------------------

local Sheet = {}
Sheet.__index = Sheet

local function new_sheet()
  return setmetatable({ cells = {}, users = {}, computed = 0 }, Sheet)
end

function Sheet:invalidate(name)
  local cell = self.cells[name]
  if cell then cell.known, cell.code = nil, nil end
  for user in pairs(self.users[name] or {}) do
    if self.cells[user].known ~= nil then self:invalidate(user) end
  end
end

function Sheet:set(name, content)
  local old = self.cells[name]
  for _, need in ipairs(old and old.needs or {}) do self.users[need][name] = nil end
  local cell = { needs = {} }
  if type(content) == "number" then
    cell.compute = function() return content end
  else
    local ok, compiled, needs = pcall(parse, content:sub(2))
    if ok then
      cell.compute, cell.needs = compiled, needs
    elseif type(compiled) == "table" then
      cell.compute = function() error(compiled, 0) end
    else
      error(compiled, 0)
    end
  end
  self.cells[name] = cell
  for _, need in ipairs(cell.needs) do
    self.users[need] = self.users[need] or {}
    self.users[need][name] = true
  end
  self:invalidate(name)
end

function Sheet:value(name)
  local cell = self.cells[name]
  if not cell then return 0 end
  if cell.known == nil then
    if cell.busy then cell_error("#CYCLE!") end
    cell.busy = true
    self.computed = self.computed + 1
    local ok, result = pcall(cell.compute, self)
    cell.busy = false
    if not ok and type(result) ~= "table" then error(result, 0) end
    cell.known = ok
    cell.result = ok and result or nil
    cell.code = not ok and result.code or nil
  end
  if cell.known then return cell.result end
  return cell_error(cell.code)
end

function Sheet:show(name)
  local ok, value = pcall(self.value, self, name)
  if ok then return string.format("%.4f", value) end
  return type(value) == "table" and value.code or error(value, 0)
end

-- An order form: A quantity, B price, C amount, D share of its block of ten,
-- E running total of the blocks, F discount -------------------------------------------

local seed = 8088
local function random(k)
  seed = seed * 16807 % 2147483647
  return seed % k
end

local sheet = new_sheet()
local function set(column, row, content, ...)
  if type(content) == "string" then content = content:format(...) end
  sheet:set(column .. row, content)
end

local quantity, price = {}, {}
for r = 1, rows do
  local first = r - (r - 1) % 10
  quantity[r], price[r] = random(6), 1 + random(500)
  set("A", r, quantity[r])
  set("B", r, price[r])
  set("C", r, "=A%d*B%d", r, r)
  set("D", r, "=IFERROR(C%d / SUM(C%d:C%d), 0) * 100", r, first, first + 9)
  if r == first then
    set("E", r, r == 1 and "=SUM(C1:C10)" or "=E%d+SUM(C%d:C%d)", r - 10, r, r + 9)
  end
  set("F", r, "=IF(C%d > 1000, (MAX(C%d, 1200) - 200) / A%d, -B%d)", r, r, r, r)
end
local last = rows - (rows - 1) % 10

local hash, failed = 0, 0
local function read_all()
  local share = 0
  for r = 1, rows do
    if r % 10 == 1 then sheet:show("E" .. r) end
    share = share + tonumber(sheet:show("D" .. r))
    local text = sheet:show("F" .. r)
    if text:sub(1, 1) == "#" then failed = failed + 1 end
    for i = 1, #text do hash = (hash * 31 + text:byte(i)) % 1000000007 end
  end
  return share
end

for _ = 1, 10 do
  for _ = 1, 5 + math.floor(rows / 10) do
    local r = random(rows) + 1
    quantity[r] = random(6)
    set("A", r, quantity[r])
  end
  read_all()
  local total = 0
  for r = 1, rows do total = total + quantity[r] * price[r] end
  if tonumber(sheet:show("E" .. last)) ~= total then error("wrong running total") end
end

print(string.format("%d rows, %d cells computed, %d errors, share %.2f, hash %d",
  rows, sheet.computed, failed, read_all(), hash))
print("total " .. sheet:show("E" .. last))

sheet:set("G1", "=G2+1")
sheet:set("G2", "=G3*2")
sheet:set("G3", "=G1")
sheet:set("G4", "=10/(A1-A1)")
sheet:set("G5", "=IFERROR(G4, AVG(1, 2, 6))")
sheet:set("G6", "=2 + * 3")
sheet:set("G7", "=NOPE(1)")
local shown = {}
for i = 1, 7 do shown[i] = sheet:show("G" .. i) end
sheet:set("G3", 20)
shown[#shown + 1] = sheet:show("G1")
print(table.concat(shown, " "))
