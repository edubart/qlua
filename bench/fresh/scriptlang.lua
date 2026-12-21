-- A small scripting language: lexer, precedence-climbing parser and a
-- tree-walking evaluator with lexical scopes and first-class functions.

local KEYWORDS = { let = true, fn = true, ["if"] = true, ["else"] = true, ["while"] = true, ["return"] = true }
local LEXEMES = {
  { "^[%a_][%w_]*", "name" }, { "^%d+%.?%d*", "number" },
  { "^[=<!]=", "operator" }, { "^[-+*/%%<=(){},;]", "operator" },
}

local function nextLexeme(source, pos)
  for _, lexeme in ipairs(LEXEMES) do
    local text = source:match(lexeme[1], pos)
    if text then return text, lexeme[2] end
  end
  error("unexpected character at " .. pos)
end

local function tokenize(source)
  local tokens, pos = {}, source:find("%S")
  while pos do
    local text, kind = nextLexeme(source, pos)
    if kind == "operator" or KEYWORDS[text] then kind = text end
    tokens[#tokens + 1] = { kind = kind, text = text }
    pos = source:find("%S", pos + #text)
  end
  tokens[#tokens + 1] = { kind = "eof", text = "<end>" }
  return tokens
end

------------------------------------------------------------------ parser
-- Binary operators: precedence and meaning
local OPERATORS = {
  ["=="] = { 1, function(a, b) return a == b end }, ["!="] = { 1, function(a, b) return a ~= b end },
  ["<"] = { 2, function(a, b) return a < b end }, ["<="] = { 2, function(a, b) return a <= b end },
  ["+"] = { 3, function(a, b) return a + b end }, ["-"] = { 3, function(a, b) return a - b end },
  ["*"] = { 4, function(a, b) return a * b end }, ["/"] = { 4, function(a, b) return a / b end },
  ["%"] = { 4, function(a, b) return a % b end },
}

local Parser = {}
Parser.__index = Parser

function Parser:peek() return self.tokens[self.index].kind end
function Parser:name() return self:expect("name").text end

function Parser:accept(kind)
  if self:peek() ~= kind then return nil end
  self.index = self.index + 1
  return self.tokens[self.index - 1]
end

function Parser:expect(kind)
  return self:accept(kind) or
    error(string.format("'%s' expected near '%s'", kind, self.tokens[self.index].text))
end

function Parser:list(close, item)
  local items = {}
  if self:accept(close) then return items end
  repeat items[#items + 1] = item(self) until not self:accept(",")
  self:expect(close)
  return items
end

function Parser:primary()
  local token = self:accept("number")
  if token then return { type = "number", value = tonumber(token.text) } end
  local node
  if self:accept("(") then
    node = self:expression()
    self:expect(")")
  elseif self:accept("fn") then
    self:expect("(")
    return { type = "function", params = self:list(")", Parser.name), body = self:block() }
  else
    node = { type = "variable", name = self:name() }
  end
  while self:accept("(") do
    node = { type = "call", callee = node, args = self:list(")", Parser.expression) }
  end
  return node
end

function Parser:expression(level)
  level = level or 1
  local left = self:primary()
  while true do
    local op = self:peek()
    local operator = OPERATORS[op]
    if not operator or operator[1] < level then return left end
    self:accept(op)
    left = { type = "binary", apply = operator[2], left = left, right = self:expression(operator[1] + 1) }
  end
end

function Parser:block()
  self:expect("{")
  local body = { type = "block" }
  while not self:accept("}") do body[#body + 1] = self:statement() end
  return body
end

function Parser:statement()
  local target
  if self:accept("let") then
    target = { type = "let", name = self:name(), self:expect("="), value = self:expression() }
  elseif self:accept("while") then
    return { type = "while", condition = self:expression(), body = self:block() }
  elseif self:accept("if") then
    target = { type = "if", condition = self:expression(), body = self:block() }
    if self:accept("else") then target.otherwise = self:block() end
    return target
  elseif self:accept("return") then
    target = { type = "return", value = self:expression() }
  else
    target = self:expression()
    if target.type == "variable" and self:accept("=") then
      target = { type = "assign", name = target.name, value = self:expression() }
    end
  end
  self:expect(";")
  return target
end

------------------------------------------------------------------ evaluator
local function newScope(parent) return setmetatable({}, { __index = parent, parent = parent }) end

local eval = {}
local function evaluate(node, scope) return eval[node.type](node, scope) end

-- Statements return true and the value when a 'return' was executed
function eval.block(node, scope)
  for _, statement in ipairs(node) do
    local returned, value = evaluate(statement, scope)
    if returned == true and (statement.type == "return" or statement.body) then return true, value end
  end
end
eval["return"] = function(node, scope) return true, evaluate(node.value, scope) end
eval["while"] = function(node, scope)
  while evaluate(node.condition, scope) do
    local returned, value = eval.block(node.body, newScope(scope))
    if returned then return true, value end
  end
end
eval["if"] = function(node, scope)
  if evaluate(node.condition, scope) then return eval.block(node.body, newScope(scope)) end
  if node.otherwise then return evaluate(node.otherwise, newScope(scope)) end
end
function eval.let(node, scope) rawset(scope, node.name, evaluate(node.value, scope)) end
function eval.assign(node, scope)
  local value = evaluate(node.value, scope)
  while rawget(scope, node.name) == nil do
    scope = getmetatable(scope).parent or error("undefined variable " .. node.name)
  end
  scope[node.name] = value
end
function eval.number(node) return node.value end
function eval.variable(node, scope) return scope[node.name] end
function eval.binary(node, scope)
  return node.apply(evaluate(node.left, scope), evaluate(node.right, scope))
end
eval["function"] = function(node, scope)
  return function(...)
    local frame, args = newScope(scope), { ... }
    for i, name in ipairs(node.params) do frame[name] = args[i] end
    return (select(2, eval.block(node.body, frame)))
  end
end
function eval.call(node, scope)
  local args = {}
  for i, arg in ipairs(node.args) do args[i] = evaluate(arg, scope) end
  return evaluate(node.callee, scope)((table.unpack or unpack)(args))
end

local SCRIPT = [[
let gcd = fn(a, b) { while b != 0 { let t = a % b; a = b; b = t; } return a; };
let counter = fn(step) { let n = 0; return fn() { n = n + step; return n; }; };
let collatz = fn(n) {
  if n == 1 { return 1; }
  if n % 2 == 0 { n = half(n); } else { n = 3 * n + 1; }
  return 1 + collatz(n);
};
let tick = counter(3); let i = 1;
while i <= limit {
  if gcd(i, 360) == 1 { tick(); }
  emit(collatz(i) * tick() + gcd(i * 12, 90) / 4.5);
  i = i + 1;
}
]]

local N = tonumber(arg and arg[1]) or 1850
local count, sum = 0, 0
local globals = {
  limit = N, half = function(n) return math.floor(n / 2) end,
  emit = function(value) count, sum = count + 1, (sum * 7 + value) % 1000003 end,
}
local parser = setmetatable({ tokens = tokenize("{" .. SCRIPT .. "}"), index = 1 }, Parser)
eval.block(parser:block(), newScope(globals))
print(string.format("scriptlang tokens=%d emitted=%d sum=%.4f", #parser.tokens, count, sum))
