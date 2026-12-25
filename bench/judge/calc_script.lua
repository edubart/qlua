--@ other small=1
-- Interpreter for a tiny scripting language: tokenizer, recursive descent
-- parser producing node objects, and evaluation with scopes and functions.

local REPEAT = tonumber(arg and arg[1]) or 60

local function class(parent)
  local c = {}
  c.__index = c
  setmetatable(c, { __index = parent })
  c.new = function(...)
    local o = setmetatable({}, c)
    if o.init then o:init(...) end
    return o
  end
  return c
end

local Scope = class()
function Scope:init(parent) self.parent, self.vars = parent, {} end
function Scope:get(name)
  local s = self
  while s and s.vars[name] == nil do s = s.parent end
  if s then return s.vars[name] end
  error("undefined variable '" .. name .. "'", 0)
end
function Scope:set(name, value)
  local s = self
  while s and s.vars[name] == nil do s = s.parent end
  s = s or self
  s.vars[name] = value
end

local Node = class()
function Node:init(v) self.value = v end
function Node:eval() error("abstract node") end
local Literal = class(Node)
function Literal:eval() return self.value end
local Name = class(Node)
function Name:eval(scope) return scope:get(self.value) end
local Assign = class(Node)
function Assign:init(n, e) self.name, self.expr = n, e end
function Assign:eval(scope) scope:set(self.name, self.expr:eval(scope)) end

local operators = {
  ["+"] = function(a, b) return a + b end,
  ["-"] = function(a, b) return a - b end,
  ["*"] = function(a, b) return a * b end,
  ["/"] = function(a, b) return math.floor(b == 0 and error("division by zero", 0) or a / b) end,
  ["%"] = function(a, b) return a % b end,
  ["<"] = function(a, b) return a < b end,
  [">"] = function(a, b) return a > b end,
  ["=="] = function(a, b) return a == b end,
}

local Binary = class(Node)
function Binary:init(op, l, r) self.op, self.left, self.right = operators[op], l, r end
function Binary:eval(scope) return self.op(self.left:eval(scope), self.right:eval(scope)) end
local Block = class(Node)
function Block:init(list) self.list = list end
function Block:eval(scope)
  for _, stmt in ipairs(self.list) do
    local result = stmt:eval(scope)
    if result ~= nil then return result end
  end
end
local If = class(Node)
function If:init(c, a, b) self.cond, self.yes, self.no = c, a, b end
function If:eval(scope)
  if self.cond:eval(scope) then return self.yes:eval(scope) end
  if self.no then return self.no:eval(scope) end
end
local While = class(Node)
function While:init(c, b) self.cond, self.body = c, b end
function While:eval(scope)
  while self.cond:eval(scope) do
    local r = self.body:eval(scope)
    if r ~= nil then return r end
  end
end
local Return = class(Node)
function Return:eval(scope) return self.value:eval(scope) end
local Function = class(Node)
function Function:init(n, params, body) self.name, self.params, self.body = n, params, body end
function Function:eval(scope) scope.vars[self.name] = { params = self.params, body = self.body, scope = scope } end
local Call = class(Node)
function Call:init(n, args) self.name, self.args = n, args end
function Call:eval(scope)
  local f = scope:get(self.name)
  if type(f) ~= "table" then error("'" .. self.name .. "' is not a function", 0) end
  local inner = Scope.new(f.scope)
  for i, p in ipairs(f.params) do inner.vars[p] = self.args[i]:eval(scope) end
  return f.body:eval(inner)
end

local function tokenize(src)
  local tokens, pos = {}, 1
  while true do
    pos = src:find("%S", pos)
    if not pos then return tokens end
    local kind, text = "number", src:match("^%d+", pos)
    if not text then kind, text = "word", src:match("^[%a_][%w_]*", pos) end
    if not text then kind, text = "symbol", src:match("^==", pos) or src:sub(pos, pos) end
    tokens[#tokens + 1] = { kind = kind, text = text }
    pos = pos + #text
  end
end

local function parse(src)
  local tokens, at = tokenize(src), 1
  local function peek() return tokens[at] and tokens[at].text end
  local function accept(text) if peek() == text then at = at + 1; return true end end
  local function expect(text)
    if not accept(text) then error("expected '" .. text .. "' near '" .. tostring(peek()) .. "'", 0) end
  end
  local function take() at = at + 1; return tokens[at - 1] end
  local expression, block
  local function listOf(item)
    local out = {}
    expect("(")
    while peek() ~= ")" do
      out[#out + 1] = item()
      if not accept(",") then break end
    end
    expect(")")
    return out
  end
  local function primary()
    local t = take()
    if not t then error("unexpected end", 0) end
    if t.kind == "number" then return Literal.new(tonumber(t.text)) end
    if t.text == "(" then
      local e = expression()
      expect(")")
      return e
    end
    if t.kind == "word" then
      if peek() == "(" then return Call.new(t.text, listOf(expression)) end
      return Name.new(t.text)
    end
    error("unexpected '" .. t.text .. "'", 0)
  end
  local function level(ops, below)
    return function()
      local left = below()
      while peek() and ops[peek()] do left = Binary.new(take().text, left, below()) end
      return left
    end
  end
  local term = level({ ["*"] = true, ["/"] = true, ["%"] = true }, primary)
  local sum = level({ ["+"] = true, ["-"] = true }, term)
  expression = level({ ["<"] = true, [">"] = true, ["=="] = true }, sum)
  local function statement()
    if accept("if") then
      local c, a = expression(), block()
      return If.new(c, a, accept("else") and block() or nil)
    elseif accept("while") then
      local c = expression()
      return While.new(c, block())
    elseif accept("return") then
      return Return.new(expression())
    elseif accept("fn") then
      local name = take().text
      local params = listOf(function() return take().text end)
      return Function.new(name, params, block())
    end
    local name = take().text
    expect("=")
    return Assign.new(name, expression())
  end
  function block()
    expect("{")
    local list = {}
    while not accept("}") do list[#list + 1] = statement() end
    return Block.new(list)
  end
  local program = {}
  while peek() do program[#program + 1] = statement() end
  return Block.new(program)
end

local programs = {
  "fn fib(n) { if n < 2 { return n } return fib(n-1) + fib(n-2) } return fib(15)",
  "n = 2 count = 0 while n < 260 { d = 2 ok = 1 while d * d < n + 1 { if n % d == 0 { ok = 0 d = n } d = d + 1 } count = count + ok n = n + 1 } return count",
  "fn gcd(a, b) { while b > 0 { t = a % b a = b b = t } return a } s = 0 i = 1 while i < 300 { s = s + gcd(i * 6, 84) i = i + 1 } return s",
  "best = 0 i = 1 while i < 60 { n = i c = 0 while n > 1 { if n % 2 == 0 { n = n / 2 } else { n = 3 * n + 1 } c = c + 1 } if c > best { best = c } i = i + 1 } return best",
  "x = 10 return x / (5 - 5)",
  "return missing + 1",
  "x = (1 + 2",
}
local results, total, failures = {}, 0, 0
for round = 1, REPEAT do
  for i, src in ipairs(programs) do
    local ok, value = pcall(function() return parse(src):eval(Scope.new()) end)
    if ok then total = total + value * round else failures = failures + 1 end
    results[i] = ok and string.format("%d", value) or value
  end
end
print(table.concat(results, " | "))
print(string.format("total %d failures %d", total, failures))
