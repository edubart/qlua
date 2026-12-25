--@ other small=1
-- A small Scheme. The reader makes nested lists, the analyser turns them into
-- Lua closures (as in SICP, section 4.1.7), and errors of the Scheme program
-- are Lua errors that carry a table. Runs a library of list functions, queens,
-- tak, a sort, a bank account with failing withdrawals.

local size = tonumber(arg and arg[1]) or 110

local board = math.min(7, 4 + math.floor(size / 20))

local NIL = setmetatable({}, { __tostring = function() return "()" end })
local Pair = {}
Pair.__index = Pair
local function cons(a, b) return setmetatable({ car = a, cdr = b }, Pair) end

local symbols = {}
local function symbol(name)
  local s = symbols[name]
  if not s then
    s = { symbol = name }
    symbols[name] = s
  end
  return s
end

local function fail(...)
  error({ scheme = table.concat({ ... }, " ") }, 0)
end

local function show(v)
  if v == NIL then return "()" end
  if v == true then return "#t" elseif v == false then return "#f" end
  if type(v) == "number" then return string.format("%d", v) end
  if type(v) == "string" then return v end
  if type(v) == "function" then return "#<procedure>" end
  if v == nil then return "#<void>" end
  if v.symbol then return v.symbol end
  local parts = {}
  while v ~= NIL do
    parts[#parts + 1] = show(v.car)
    v = v.cdr
  end
  return "(" .. table.concat(parts, " ") .. ")"
end

-- Reader: lists of the program are Lua arrays ---------------------------------

local function read(text)
  local tokens = {}
  text = text:gsub(";[^\n]*", ""):gsub("[()']", " %0 ")
  for token in text:gmatch("%S+") do tokens[#tokens + 1] = token end
  local at = 0
  local function form()
    at = at + 1
    local token = tokens[at]
    if token == "(" then
      local list = {}
      while tokens[at + 1] ~= ")" do
        if not tokens[at + 1] then fail("missing )") end
        list[#list + 1] = form()
      end
      at = at + 1
      return list
    elseif token == "'" then
      return { symbol("quote"), form() }
    elseif token == "#t" then return true
    elseif token == "#f" then return false
    end
    return tonumber(token) or symbol(token)
  end
  local program = {}
  while at < #tokens do program[#program + 1] = form() end
  return program
end

-- Analyser: every form becomes function(env) ------------------------------------

local special = {}

local function analyse(x)
  if type(x) ~= "table" then
    return function() return x end
  end
  if x.symbol then
    local name = x.symbol
    return function(env)
      local e = env
      repeat
        local v = e.vars[name]
        if v ~= nil then return v end
        e = e.up
      until not e
      fail("unbound variable", name)
    end
  end
  local head = x[1]
  if type(head) == "table" and special[head.symbol] then return special[head.symbol](x) end
  local f, args = analyse(head), {}
  for i = 2, #x do args[i - 1] = analyse(x[i]) end
  local a, b, c = args[1], args[2], args[3]
  if #args == 0 then return function(env) return f(env)() end
  elseif #args == 1 then return function(env) return f(env)(a(env)) end
  elseif #args == 2 then return function(env) return f(env)(a(env), b(env)) end
  elseif #args == 3 then return function(env) return f(env)(a(env), b(env), c(env)) end
  end
  fail("too many arguments")
end

local function sequence(x, from)
  local body = analyse(x[from])
  for i = from + 1, #x do
    local first, second = body, analyse(x[i])
    body = function(env)
      first(env)
      return second(env)
    end
  end
  return body
end

local function quoted(x)
  if type(x) ~= "table" or x.symbol then return x end
  local list = NIL
  for i = #x, 1, -1 do list = cons(quoted(x[i]), list) end
  return list
end

function special.quote(x)
  local value = quoted(x[2])
  return function() return value end
end

special["if"] = function(x)
  local test, yes, no = analyse(x[2]), analyse(x[3]), analyse(x[4])
  return function(env)
    if test(env) ~= false then return yes(env) end
    return no(env)
  end
end

local function lambda(params, body)
  local names = {}
  for i, p in ipairs(params) do names[i] = p.symbol end
  return function(env)
    return function(...)
      if select("#", ...) ~= #names then fail("wrong number of arguments") end
      local vars = {}
      for i, name in ipairs(names) do vars[name] = (select(i, ...)) end
      return body({ vars = vars, up = env })
    end
  end
end

function special.lambda(x) return lambda(x[2], sequence(x, 3)) end

function special.define(x)
  local target, value = x[2], nil
  if target.symbol then
    value = analyse(x[3])
  else
    local params = {}
    for i = 2, #target do params[i - 1] = target[i] end
    value, target = lambda(params, sequence(x, 3)), target[1]
  end
  return function(env) env.vars[target.symbol] = value(env) end
end

special["set!"] = function(x)
  local name, value = x[2].symbol, analyse(x[3])
  return function(env)
    local e = env
    while e and e.vars[name] == nil do e = e.up end
    if not e then fail("unbound variable", name) end
    e.vars[name] = value(env)
  end
end

function special.let(x)
  local call = { { symbol("lambda"), {} } }
  for i, binding in ipairs(x[2]) do
    call[1][2][i] = binding[1]
    call[i + 1] = binding[2]
  end
  for i = 3, #x do call[1][i] = x[i] end
  return analyse(call)
end

-- (try expression default): the default when the expression fails
function special.try(x)
  local risky, default = analyse(x[2]), analyse(x[3])
  return function(env)
    local ok, result = pcall(risky, env)
    if ok then return result end
    if type(result) ~= "table" or not result.scheme then error(result, 0) end
    return default(env)
  end
end

local function pair(v)
  if getmetatable(v) ~= Pair then fail("not a pair:", show(v)) end
  return v
end

local globals = { vars = {
  ["+"] = function(a, b) return a + b end,
  ["-"] = function(a, b) return a - b end,
  ["*"] = function(a, b) return a * b end,
  ["="] = function(a, b) return a == b end,
  ["<"] = function(a, b) return a < b end,
  modulo = function(a, b) if b == 0 then fail("division by zero") end return a % b end,
  cons = cons,
  car = function(p) return pair(p).car end,
  cdr = function(p) return pair(p).cdr end,
  ["null?"] = function(v) return v == NIL end,
  ["not"] = function(v) return v == false end,
  ["error"] = function(what) fail(show(what)) end,
  size = size,
  board = board,
} }

local source = [[
(define (fold f acc l) (if (null? l) acc (fold f (f acc (car l)) (cdr l))))
(define (reverse l) (fold (lambda (acc x) (cons x acc)) '() l))
(define (map f l) (if (null? l) '() (cons (f (car l)) (map f (cdr l)))))
(define (filter p l)
  (if (null? l) '() (if (p (car l)) (cons (car l) (filter p (cdr l))) (filter p (cdr l)))))
(define (append a b) (if (null? a) b (cons (car a) (append (cdr a) b))))
(define (iota from to) (if (< to from) '() (cons from (iota (+ from 1) to))))
(define (length l) (fold (lambda (n x) (+ n 1)) 0 l))

(define (safe? queen dist placed)      ; queens
  (if (null? placed) #t
    (let ((d (- (car placed) queen)))
      (if (= d 0) #f (if (= d dist) #f (if (= d (- 0 dist)) #f
        (safe? queen (+ dist 1) (cdr placed))))))))
(define (queens n)
  (define (place row placed)
    (if (= row 0) 1
      (fold (lambda (sum q) (if (safe? q 1 placed) (+ sum (place (- row 1) (cons q placed))) sum))
            0 (iota 1 n))))
  (place n '()))
(define (tak x y z)
  (if (not (< y x)) z (tak (tak (- x 1) y z) (tak (- y 1) z x) (tak (- z 1) x y))))
(define (sort l)
  (if (null? l) '()
    (let ((p (car l)) (rest (cdr l)))
      (append (sort (filter (lambda (x) (< x p)) rest))
              (cons p (sort (filter (lambda (x) (not (< x p))) rest)))))))
(define (randoms n seed)
  (if (= n 0) '() (let ((s (modulo (* seed 16807) 2147483647))) (cons (modulo s 1000) (randoms (- n 1) s)))))
(define (account balance)              ; closures with state, and errors
  (lambda (amount)
    (if (< balance amount) (error 'insufficient) (set! balance (- balance amount)))
    balance))
(define withdraw (account (* 1500 (* size size))))
(define refused 0)
(define (spend k)
  (if (= k 0) (withdraw 0)
    (let ((left (try (withdraw (* k 5)) -1)))
      (if (< left 0) (set! refused (+ refused 1)) #t)
      (spend (- k 1)))))
(define (rounds k acc)
  (if (= k 0) acc
    (rounds (- k 1) (+ acc (length (sort (randoms 120 k)))))))
(define spent (spend (* size 30)))
(cons (rounds size 0) (cons (queens board) (cons (tak (+ board 3) board 1) (cons spent (cons refused '())))))
(reverse (map (lambda (x) (* x x)) (iota 1 9)))
(fold (lambda (ok p) (if ok (not (< (cdr p) (car p))) #f)) #t
  (let ((l (sort (randoms 40 77)))) (map (lambda (x) (cons x x)) l)))
(try (car (modulo 5 0)) 'caught)
]]

for _, form in ipairs(read(source)) do
  local value = analyse(form)(globals)
  if value ~= nil then print(show(value)) end
end
local ok, err = pcall(analyse(read("(undefined 1)")[1]), globals)
print(ok, err.scheme)
local known = { [4] = 2, [5] = 10, [6] = 4, [7] = 40 }
if globals.vars.queens(board) ~= known[board] then error("wrong number of queens") end
