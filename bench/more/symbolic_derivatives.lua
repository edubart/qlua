--@ other small=40
-- Symbolic differentiation with operator metamethods. Random expressions in x
-- and y are differentiated twice, simplified on the way and printed. The value
-- of each derivative is compared with one found by automatic differentiation.

local count = tonumber(arg and arg[1]) or 2800

local Expr = {}
Expr.__index = Expr

local function node(op, a, b)
  return setmetatable({ op = op, a = a, b = b }, Expr)
end

local function num(v) return node("num", v) end
local function var(name) return node("var", name) end
local function lift(v) return type(v) == "number" and num(v) or v end

local function isnum(e, v)
  return e.op == "num" and (v == nil or e.a == v)
end

local LIMIT = 1e6

local function same(p, q)
  if p == q then return true end
  if type(p) ~= "table" or type(q) ~= "table" then return false end
  return p.op == q.op and same(p.a, q.a) and same(p.b, q.b)
end

function Expr.__add(p, q)
  p, q = lift(p), lift(q)
  if isnum(p) and isnum(q) then return num(p.a + q.a) end
  if isnum(p, 0) then return q end
  if isnum(q, 0) then return p end
  if isnum(q) then p, q = q, p end
  if same(p, q) then return 2 * p end
  return node("+", p, q)
end

function Expr.__sub(p, q)
  p, q = lift(p), lift(q)
  if isnum(p) and isnum(q) then return num(p.a - q.a) end
  if isnum(q, 0) then return p end
  if same(p, q) then return num(0) end
  return node("-", p, q)
end

function Expr.__mul(p, q)
  p, q = lift(p), lift(q)
  if isnum(q) then p, q = q, p end
  if isnum(p, 0) then return p end
  if isnum(p, 1) then return q end
  if isnum(p) and isnum(q) then return num(p.a * q.a) end
  if isnum(p) and q.op == "*" and isnum(q.a) and math.abs(p.a * q.a.a) < LIMIT then
    return num(p.a * q.a.a) * q.b
  end
  if same(p, q) then return p ^ 2 end
  return node("*", p, q)
end

function Expr.__div(p, q)
  p, q = lift(p), lift(q)
  if isnum(p, 0) or isnum(q, 1) then return p end
  if same(p, q) then return num(1) end
  return node("/", p, q)
end

function Expr.__pow(p, k)
  if k == 0 then return num(1) end
  if k == 1 then return p end
  return node("^", p, k)
end

function Expr.__unm(p) return -1 * p end

local function sin(e) return node("sin", e) end
local function cos(e) return node("cos", e) end
local function exp(e) return node("exp", e) end

local rules = {
  num = function() return num(0) end,
  var = function(e, x) return num(e.a == x and 1 or 0) end,
  ["+"] = function(e, x) return e.a:diff(x) + e.b:diff(x) end,
  ["-"] = function(e, x) return e.a:diff(x) - e.b:diff(x) end,
  ["*"] = function(e, x) return e.a:diff(x) * e.b + e.a * e.b:diff(x) end,
  ["/"] = function(e, x) return (e.a:diff(x) * e.b - e.a * e.b:diff(x)) / e.b ^ 2 end,
  ["^"] = function(e, x) return e.b * e.a ^ (e.b - 1) * e.a:diff(x) end,
  sin = function(e, x) return cos(e.a) * e.a:diff(x) end,
  cos = function(e, x) return -sin(e.a) * e.a:diff(x) end,
  exp = function(e, x) return e * e.a:diff(x) end,
}

function Expr:diff(x) return rules[self.op](self, x) end

function Expr:__tostring()
  local op = self.op
  if op == "num" then return string.format("%d", self.a) end
  if op == "var" then return self.a end
  if op == "^" then return tostring(self.a) .. "^" .. string.format("%d", self.b) end
  if self.b then return "(" .. tostring(self.a) .. " " .. op .. " " .. tostring(self.b) .. ")" end
  return op .. "(" .. tostring(self.a) .. ")"
end

function Expr:size()
  if self.op == "num" or self.op == "var" then return 1 end
  return 1 + self.a:size() + (type(self.b) == "table" and self.b:size() or 0)
end

-- Evaluates to the value and the first and second derivative by x (a jet).
local function jet(e, x, y)
  local op = e.op
  if op == "num" then return e.a, 0, 0 end
  if op == "var" then
    if e.a == "x" then return x, 1, 0 end
    return y, 0, 0
  end
  local u, du, ddu = jet(e.a, x, y)
  local f, df, ddf   -- of one argument, then the chain rule
  if op == "sin" then
    f, df, ddf = math.sin(u), math.cos(u), -math.sin(u)
  elseif op == "cos" then
    f, df, ddf = math.cos(u), -math.sin(u), -math.cos(u)
  elseif op == "exp" then
    f = math.exp(u)
    df, ddf = f, f
  elseif op == "^" then
    local k = e.b
    f, df, ddf = u ^ k, k * u ^ (k - 1), k * (k - 1) * u ^ (k - 2)
  else
    local v, dv, ddv = jet(e.b, x, y)
    if op == "+" then return u + v, du + dv, ddu + ddv end
    if op == "-" then return u - v, du - dv, ddu - ddv end
    if op == "*" then return u * v, du * v + u * dv, ddu * v + 2 * du * dv + u * ddv end
    local q = u / v
    local dq = (du - q * dv) / v
    return q, dq, (ddu - 2 * dq * dv - q * ddv) / v
  end
  return f, df * du, ddf * du * du + df * ddu
end

local seed = 99
local function random(k)
  seed = seed * 16807 % 2147483647
  return seed % k + 1
end

local x, y = var("x"), var("y")

local function generate(depth)
  if depth == 0 then
    local k = random(5)
    if k <= 3 then return x elseif k == 4 then return y end
    return num(random(5))
  end
  local kind = random(8)
  local a = generate(depth - 1)
  if kind == 1 then return sin(a) end
  if kind == 2 then return cos(a) end
  if kind == 3 then return exp(sin(a)) end
  if kind == 4 then return a ^ (random(2) + 1) end
  local b = generate(depth - 1)
  if kind == 5 then return a + b end
  if kind == 6 then return a - b end
  if kind == 7 then return a * b end
  return a / (b ^ 2 + 1)
end

local function close(a, b)
  return math.abs(a - b) <= 1e-6 * (1 + math.abs(a) + math.abs(b))
end

local nodes, length, hash, longest = 0, 0, 0, ""
for _ = 1, count do
  local e = generate(4)
  local d1 = e:diff("x")
  local d2 = d1:diff("x")
  local _, slope, curve = jet(e, 0.375, 0.75)
  if not close((jet(d1, 0.375, 0.75)), slope) or not close((jet(d2, 0.375, 0.75)), curve) then
    error("wrong derivative of " .. tostring(e))
  end
  nodes = nodes + e:size() + d1:size() + d2:size()
  local text = tostring(d2)
  length = length + #text
  for word in text:gmatch("%w+") do
    hash = (hash * 33 + #word * 7 + word:byte()) % 1000000007
  end
  if #text > #longest and #text < 60 then longest = text end
end

local sample = (x * sin(x)) ^ 2
print(tostring(sample), tostring(sample:diff("x")))
print(string.format("%d expressions, %d nodes, %d characters, hash %d", count, nodes, length, hash))
print(longest)
