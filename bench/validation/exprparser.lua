-- A small calculator language: a recursive-descent parser producing an AST
-- of nested tables and a tree-walking evaluator with a symbol table,
-- built-in functions and user-defined functions ("let f(x, y) = ...").
-- Runs generated programs; errors (division by zero, unknown names,
-- overflow) are raised with error() and caught with pcall.

local N = tonumber(arg and arg[1]) or 2000  -- number of programs

local format, concat, find, sub = string.format, table.concat, string.find, string.sub
local floor, abs, sqrt = math.floor, math.abs, math.sqrt
local unpack = table.unpack or unpack

local seed = 31337
local function rand(n)
  seed = (seed * 16807) % 2147483647
  return seed % n
end

---------------------------------------------------------------- lexer

local function tokenize(src)
  local tokens = {}
  local pos, len = 1, #src
  while pos <= len do
    local s, e = find(src, "^%s+", pos)
    if s then pos = e + 1 end
    if pos > len then break end
    local tok
    s, e, tok = find(src, "^(%d+%.?%d*)", pos)
    if s then
      tokens[#tokens + 1] = { type = "num", value = tonumber(tok) }
    else
      s, e, tok = find(src, "^([%a_][%w_]*)", pos)
      if s then
        if tok == "let" then
          tokens[#tokens + 1] = { type = "let" }
        else
          tokens[#tokens + 1] = { type = "name", value = tok }
        end
      else
        s, e, tok = find(src, "^([%+%-%*/%(%),=;<>])", pos)
        if not s then
          error({ kind = "syntax", msg = "unexpected character " .. sub(src, pos, pos) })
        end
        tokens[#tokens + 1] = { type = tok }
      end
    end
    pos = e + 1
  end
  tokens[#tokens + 1] = { type = "eof" }
  return tokens
end

---------------------------------------------------------------- parser

local Parser = {}
Parser.__index = Parser

function Parser.new(tokens)
  return setmetatable({ tokens = tokens, i = 1 }, Parser)
end

function Parser:peek() return self.tokens[self.i] end

function Parser:advance()
  local t = self.tokens[self.i]
  self.i = self.i + 1
  return t
end

function Parser:expect(ty)
  local t = self:advance()
  if t.type ~= ty then
    error({ kind = "syntax", msg = "expected " .. ty .. " got " .. t.type })
  end
  return t
end

local binary_prec = { ["<"] = 1, [">"] = 1, ["+"] = 2, ["-"] = 2, ["*"] = 3, ["/"] = 3 }

function Parser:primary()
  local t = self:advance()
  if t.type == "num" then
    return { op = "num", value = t.value }
  elseif t.type == "name" then
    if self:peek().type == "(" then
      self:advance()
      local args = {}
      if self:peek().type ~= ")" then
        repeat
          args[#args + 1] = self:expression(0)
          local more = self:peek().type == ","
          if more then self:advance() end
        until not more
      end
      self:expect(")")
      return { op = "call", name = t.value, args = args }
    end
    return { op = "var", name = t.value }
  elseif t.type == "(" then
    local e = self:expression(0)
    self:expect(")")
    return e
  elseif t.type == "-" then
    return { op = "neg", arg = self:primary() }
  end
  error({ kind = "syntax", msg = "unexpected " .. t.type })
end

-- precedence climbing
function Parser:expression(min_prec)
  local left = self:primary()
  while true do
    local op = self:peek().type
    local prec = binary_prec[op]
    if not prec or prec <= min_prec then break end
    self:advance()
    local right = self:expression(prec)
    left = { op = op, left = left, right = right }
  end
  return left
end

function Parser:statement()
  if self:peek().type == "let" then
    self:advance()
    local name = self:expect("name").value
    if self:peek().type == "(" then
      self:advance()
      local params = {}
      if self:peek().type ~= ")" then
        repeat
          params[#params + 1] = self:expect("name").value
          local more = self:peek().type == ","
          if more then self:advance() end
        until not more
      end
      self:expect(")")
      self:expect("=")
      return { op = "defn", name = name, params = params, body = self:expression(0) }
    end
    self:expect("=")
    return { op = "assign", name = name, value = self:expression(0) }
  end
  return { op = "print", value = self:expression(0) }
end

function Parser:program()
  local stmts = {}
  while self:peek().type ~= "eof" do
    stmts[#stmts + 1] = self:statement()
    if self:peek().type == ";" then self:advance() end
  end
  return stmts
end

---------------------------------------------------------------- evaluator

local LIMIT = 1e7       -- operands of '*' must stay below this
local MAX_DEPTH = 60

local function fail(kind, msg) error({ kind = kind, msg = msg }) end

local builtins = {
  max = function(a, b) if a > b then return a end return b end,
  min = function(a, b) if a < b then return a end return b end,
  abs = function(a) return abs(a) end,
  avg = function(a, b) return (a + b) / 2 end,
  floor = function(a) return floor(a) end,
  hyp = function(a, b) return sqrt(a * a + b * b) end,
  clamp = function(x, lo, hi)
    if x < lo then return lo elseif x > hi then return hi end
    return x
  end,
}

local eval

local function new_scope(parent)
  return { vars = {}, parent = parent }
end

local function lookup(scope, name)
  while scope do
    local v = scope.vars[name]
    if v ~= nil then return v end
    scope = scope.parent
  end
  fail("name", "undefined variable " .. name)
end

local handlers = {}

handlers.num = function(node) return node.value end
handlers.var = function(node, env) return lookup(env.scope, node.name) end
handlers.neg = function(node, env) return -eval(node.arg, env) end
handlers["+"] = function(node, env) return eval(node.left, env) + eval(node.right, env) end
handlers["-"] = function(node, env) return eval(node.left, env) - eval(node.right, env) end
handlers["*"] = function(node, env)
  local a, b = eval(node.left, env), eval(node.right, env)
  if abs(a) >= LIMIT or abs(b) >= LIMIT then fail("overflow", "number too large") end
  return a * b
end
handlers["/"] = function(node, env)
  local a, b = eval(node.left, env), eval(node.right, env)
  if b == 0 then fail("divzero", "division by zero") end
  return a / b
end
handlers["<"] = function(node, env)
  if eval(node.left, env) < eval(node.right, env) then return 1 end
  return 0
end
handlers[">"] = function(node, env)
  if eval(node.left, env) > eval(node.right, env) then return 1 end
  return 0
end
handlers.call = function(node, env)
  local args = {}
  for i = 1, #node.args do args[i] = eval(node.args[i], env) end
  local f = env.functions[node.name]
  if f then
    if #args ~= #f.params then fail("arity", "wrong number of arguments to " .. node.name) end
    if env.depth >= MAX_DEPTH then fail("depth", "recursion too deep") end
    local scope = new_scope(env.globals)
    for i = 1, #f.params do scope.vars[f.params[i]] = args[i] end
    local saved = env.scope
    env.scope = scope
    env.depth = env.depth + 1
    local r = eval(f.body, env)
    env.depth = env.depth - 1
    env.scope = saved
    return r
  end
  local b = builtins[node.name]
  if not b then fail("name", "undefined function " .. node.name) end
  return b(unpack(args))
end

function eval(node, env)
  env.steps = env.steps + 1
  return handlers[node.op](node, env)
end

local function record_error(err, totals)
  if type(err) ~= "table" then error(err, 0) end
  totals.errors[err.kind] = (totals.errors[err.kind] or 0) + 1
end

local var_names = { "a", "b", "c", "rate", "width", "height", "n" }

-- Parse once, then evaluate the program for several sets of inputs (the
-- way a spreadsheet or a rules engine recomputes a formula).
local function run_program(src, totals, runs)
  local ok, ast = pcall(function() return Parser.new(tokenize(src)):program() end)
  if not ok then return record_error(ast, totals) end
  for r = 1, runs do
    local ok2, err = pcall(function()
      local globals = new_scope(nil)
      for i = 1, #var_names do globals.vars[var_names[i]] = r + i end
      local env = { scope = globals, globals = globals, functions = {}, depth = 0, steps = 0 }
      for i = 1, #ast do
        local s = ast[i]
        if s.op == "defn" then
          env.functions[s.name] = s
        elseif s.op == "assign" then
          globals.vars[s.name] = eval(s.value, env)
        else
          local v = eval(s.value, env)
          totals.sum = totals.sum + v
          totals.printed = totals.printed + 1
        end
      end
      totals.steps = totals.steps + env.steps
    end)
    if not ok2 then record_error(err, totals) end
  end
end

---------------------------------------------------------------- generator

local fn_builtin = { "max", "min", "abs", "avg", "floor", "hyp", "clamp" }
local arity = { max = 2, min = 2, abs = 1, avg = 2, floor = 1, hyp = 2, clamp = 3 }
local ops = { "+", "-", "*", "/", "+", "-", "*", "<", ">" }

local gen_expr
function gen_expr(depth, params, userfns)
  local r = rand(12)
  if depth >= 4 or r < 3 then
    local k = rand(3)
    if k == 0 then return tostring(1 + rand(9)) end
    if k == 1 then return tostring(rand(10)) .. "." .. tostring(rand(10)) end
    if params and rand(2) == 0 then return params[rand(#params) + 1] end
    return var_names[rand(#var_names) + 1]
  elseif r < 8 then
    return gen_expr(depth + 1, params, userfns) .. " " .. ops[rand(#ops) + 1] .. " "
        .. gen_expr(depth + 1, params, userfns)
  elseif r < 9 then
    return "(" .. gen_expr(depth + 1, params, userfns) .. ")"
  elseif r < 10 then
    return "-" .. gen_expr(depth + 1, params, userfns)
  elseif r < 11 and #userfns > 0 then
    local f = userfns[rand(#userfns) + 1]
    local args = {}
    for i = 1, f.n do args[i] = gen_expr(depth + 1, params, userfns) end
    return f.name .. "(" .. concat(args, ", ") .. ")"
  end
  local name = fn_builtin[rand(#fn_builtin) + 1]
  local args = {}
  for i = 1, arity[name] do args[i] = gen_expr(depth + 1, params, userfns) end
  return name .. "(" .. concat(args, ", ") .. ")"
end

local function gen_program(k)
  local lines = {}
  local userfns = {}
  for f = 1, 1 + rand(3) do
    local n = 1 + rand(3)
    local params = {}
    for i = 1, n do params[i] = "p" .. i end
    local name = "f" .. f
    -- functions may call the ones defined before them (no recursion)
    lines[#lines + 1] = "let " .. name .. "(" .. concat(params, ", ") .. ") = "
        .. gen_expr(1, params, userfns)
    userfns[#userfns + 1] = { name = name, n = n }
  end
  for _ = 1, 6 + rand(6) do
    if rand(4) == 0 then
      lines[#lines + 1] = "let " .. var_names[rand(#var_names) + 1] .. " = " .. gen_expr(1, nil, userfns)
    else
      lines[#lines + 1] = gen_expr(0, nil, userfns)
    end
  end
  if k % 50 == 0 then lines[#lines + 1] = "undefined_thing(1)" end
  if k % 70 == 0 then lines[#lines + 1] = "let = 3" end
  return concat(lines, ";\n")
end

---------------------------------------------------------------- main

-- known answers first
do
  local t = { sum = 0, printed = 0, steps = 0, errors = {} }
  run_program("let sq(x) = x * x; let a = 3; sq(a + 1) - 2 * 3 + max(1, 7) / 7", t, 1)
  assert(t.sum == 11 and t.printed == 1, "calculator self-test failed")
  run_program("let f(x) = f(x); f(1)", t, 1)
  assert(t.errors.depth == 1, "recursion limit self-test failed")
  run_program("1 / (2 - 2)", t, 1)
  assert(t.errors.divzero == 1, "division by zero self-test failed")
end

local totals = { sum = 0, printed = 0, steps = 0, errors = {} }
local srcbytes = 0
for k = 1, N do
  local src = gen_program(k)
  srcbytes = srcbytes + #src
  run_program(src, totals, 8)
end

local e = totals.errors
print(format("exprparser programs=%d bytes=%d printed=%d steps=%d divzero=%d overflow=%d name=%d syntax=%d sum=%.6f",
  N, srcbytes, totals.printed, totals.steps, e.divzero or 0, e.overflow or 0,
  e.name or 0, e.syntax or 0, totals.sum))
