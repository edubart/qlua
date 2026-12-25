--@ other small=1
-- A small Lisp: reader, evaluator with closures and tail calls, a prelude written in
-- the language itself, and error reporting through pcall.

local REPEAT = tonumber(arg and arg[1]) or 28
local unpack = table.unpack or unpack

local Symbol = { __tostring = function(s) return s.name end }
local symbols = {}
local function sym(name)
  symbols[name] = symbols[name] or setmetatable({ name = name }, Symbol)
  return symbols[name]
end

local Nil = {}
local Pair = {}
local function cons(a, b) return setmetatable({ a, b }, Pair) end
local function isPair(x) return getmetatable(x) == Pair end
local list
function list(first, ...)
  if first == nil then return Nil end
  return cons(first, list(...))
end

local function show(x)
  if type(x) == "number" then return string.format("%d", x) end
  if type(x) == "string" then return string.format("%q", x) end
  if not isPair(x) then return x == Nil and "()" or tostring(x) end
  local out = {}
  while x ~= Nil do
    out[#out + 1], x = show(x[1]), x[2]
  end
  return "(" .. table.concat(out, " ") .. ")"
end

local function tokenize(src)
  local tokens, pos = {}, 1
  while true do
    pos = src:match("^%s*()", pos)
    if pos > #src then return tokens end
    local word, after = src:match("^([()'])()", pos)
    if not word then word, after = src:match('^("[^"]*")()', pos) end
    if not word then word, after = src:match("^([^%s()'\"]+)()", pos) end
    tokens[#tokens + 1] = word or error("open string", 0)
    pos = after
  end
end

local function parse(tokens)
  local i = 1
  local function read()
    local t = tokens[i]
    if not t then error("unexpected end", 0) end
    i = i + 1
    if t == "(" then
      local items = {}
      while tokens[i] ~= ")" do items[#items + 1] = read() end
      i = i + 1
      return list(unpack(items))
    elseif t == "'" then
      return list(sym "quote", read())
    elseif t == "#t" or t == "#f" then
      return t == "#t"
    elseif t:sub(1, 1) == '"' then
      return t:sub(2, -2)
    end
    return tonumber(t) or sym(t)
  end
  return function() return tokens[i] and read() end
end

local Env = {}
Env.__index = Env
function Env.new(outer) return setmetatable({ vars = {}, outer = outer }, Env) end
function Env:find(s)
  local e = self
  while e do
    if e.vars[s] ~= nil then return e.vars end
    e = e.outer
  end
  error("unbound variable " .. s.name, 0)
end

local steps, eval = 0, nil
local special = { [sym "quote"] = function(x) return x[2][1] end }
special[sym "define"] = function(x, env)
  local target = x[2][1]
  if isPair(target) then
    env.vars[target[1]] = { params = target[2], body = x[2][2], env = env }
  else
    env.vars[target] = eval(x[2][2][1], env)
  end
  return Nil
end
special[sym "set!"] = function(x, env)
  env:find(x[2][1])[x[2][1]] = eval(x[2][2][1], env)
  return Nil
end
special[sym "lambda"] = function(x, env) return { params = x[2][1], body = x[2][2], env = env } end

local IF, BEGIN, COND, LET = sym "if", sym "begin", sym "cond", sym "let"
-- all but the last expression, which the caller goes on with
local function sequence(body, env)
  while body[2] ~= Nil do
    eval(body[1], env)
    body = body[2]
  end
  return body[1]
end
function eval(x, env)
  while true do
    steps = steps + 1
    local mt = getmetatable(x)
    if mt == Symbol then return env:find(x)[x] end
    if mt ~= Pair then return x end
    local head, rest = x[1], x[2]
    if special[head] then
      return special[head](x, env)
    elseif head == IF then
      x = eval(rest[1], env) and rest[2][1] or rest[2][2][1]
    elseif head == BEGIN then
      x = sequence(rest, env)
    elseif head == COND then
      while not eval(rest[1][1], env) do rest = rest[2] end
      x = sequence(rest[1][2], env)
    elseif head == LET then
      local inner = Env.new(env)
      local b = rest[1]
      while b ~= Nil do
        inner.vars[b[1][1]], b = eval(b[1][2][1], env), b[2]
      end
      x, env = sequence(rest[2], inner), inner
    else
      local f, args = eval(head, env), {}
      while rest ~= Nil do
        args[#args + 1], rest = eval(rest[1], env), rest[2]
      end
      if type(f) == "function" then return f(unpack(args)) end
      env = Env.new(f.env)
      local p = f.params
      for _, arg in ipairs(args) do
        env.vars[p[1]], p = arg, p[2]
      end
      if p ~= Nil then error("missing argument " .. p[1].name, 0) end
      x = sequence(f.body, env)
    end
  end
end
local top = Env.new()
for name, f in pairs {
  ["+"] = function(a, b) return a + b end, ["-"] = function(a, b) return a - b end,
  ["*"] = function(a, b) return a * b end, ["<"] = function(a, b) return a < b end,
  ["="] = function(a, b) return a == b end, ["mod"] = function(a, b) return a % b end,
  ["car"] = function(p) if not isPair(p) then error("car of " .. show(p), 0) end return p[1] end,
  ["cdr"] = function(p) return p[2] end, ["cons"] = cons, ["list"] = list,
  ["null?"] = function(x) return x == Nil end, ["not"] = function(x) return x == false end,
  ["append2"] = function(a, b) return a .. b end,
} do top.vars[sym(name)] = f end

local function run(src)
  local result
  for form in parse(tokenize(src)) do result = eval(form, top) end
  return result
end

run [[
(define (map f l) (if (null? l) '() (cons (f (car l)) (map f (cdr l)))))
(define (filter p l) (cond ((null? l) '()) ((p (car l)) (cons (car l) (filter p (cdr l)))) (#t (filter p (cdr l)))))
(define (fold f a l) (if (null? l) a (fold f (f a (car l)) (cdr l))))
(define (range a b) (if (< a b) (cons a (range (+ a 1) b)) '()))
(define (append a b) (if (null? a) b (cons (car a) (append (cdr a) b))))
(define (length l) (fold (lambda (n x) (+ n 1)) 0 l))
]]

local programs = {
  "(define (fib n) (if (< n 2) n (+ (fib (- n 1)) (fib (- n 2))))) (fib 14)",
  [[(define (sort l) (if (null? l) l (let ((p (car l)) (r (cdr l)))
      (append (sort (filter (lambda (x) (< x p)) r)) (cons p (sort (filter (lambda (x) (not (< x p))) r)))))))
    (sort (map (lambda (x) (mod (* x 37) 101)) (range 1 60)))]],
  [[(define (safe? q d l) (cond ((null? l) #t) ((= (car l) q) #f) ((= (car l) (+ q d)) #f) ((= (car l) (- q d)) #f)
      (#t (safe? q (+ d 1) (cdr l)))))
    (define (queens k n) (if (= k 0) '(()) (fold (lambda (acc b) (append acc
      (map (lambda (q) (cons q b)) (filter (lambda (q) (safe? q 1 b)) (range 1 (+ n 1)))))) '() (queens (- k 1) n))))
    (length (queens 5 5))]],
  [[(define (counter) (let ((n 0)) (lambda (by) (set! n (+ n by)) n))) (define c (counter))
    (define (loop i) (if (= i 0) (c 0) (begin (c i) (loop (- i 1))))) (loop 400)]],
  [[(define s (fold append2 "" (map (lambda (x) (if (= 0 (mod x 3)) "fizz" "-")) (range 1 20)))) s]],
  "(car (cdr '(1)))", "(undefined-thing 3)", "((lambda (x) x))", "(1 2",
}

local sum = 0
for round = 1, REPEAT do
  for _, src in ipairs(programs) do
    local ok, result = pcall(run, src)
    local text = ok and show(result) or "error: " .. result
    if round == 1 and #text < 40 then print(text) end
    for i = 1, #text do sum = (sum * 33 + text:byte(i)) % 1000000007 end
  end
end
print(string.format("%d steps, checksum %d", steps, sum))
