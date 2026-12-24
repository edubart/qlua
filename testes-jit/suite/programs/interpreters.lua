-- Small languages: a Lisp, a stack machine with a compiler of expressions,
-- Brainf***, a regular expression matcher, a Forth, a Lua tokenizer.
local L = dofile "../_lib.lua"

-- Lisp
do
  local Sym = setmetatable({}, {__index = function(t, k) local s = setmetatable({name = k}, {__tostring = function(s) return s.name end}); t[k] = s; return s end})
  local function parse(src)
    local pos = 1
    local function expr()
      pos = src:match("^%s*()", pos)
      local c = src:sub(pos, pos)
      if c == "(" then
        pos = pos + 1; local list = {}
        while true do
          pos = src:match("^%s*()", pos)
          if src:sub(pos, pos) == ")" then pos = pos + 1; return list elseif pos > #src then error("missing )", 0) end
          list[#list + 1] = expr()
        end
      elseif c == "'" then pos = pos + 1; return {Sym.quote, (expr())}
      elseif c == '"' then local s, e = src:match('^"([^"]*)"()', pos); pos = e; return s end
      local w, e = src:match("^([^%s()]+)()", pos); if not w then error("unexpected " .. c, 0) end
      pos = e; return tonumber(w) or Sym[w]
    end
    return function() if src:find("%S", pos) then return expr() end end
  end
  local function newenv(parent, names, vals) local e = {} if names then for i, n in ipairs(names) do e[n] = vals[i] end end return setmetatable(e, {__index = parent}) end
  local function lookupset(env, k, v) while env do if rawget(env, k) ~= nil then rawset(env, k, v) return end env = getmetatable(env).__index end error("undefined " .. tostring(k), 0) end
  local eval
  local special = {
    quote = function(x) return x[2] end,
    ["if"] = function(x, env) if eval(x[2], env) then return eval(x[3], env) elseif x[4] ~= nil then return eval(x[4], env) end return false end,
    define = function(x, env) if type(x[2]) == "table" and not x[2].name then local name, params = x[2][1], {table.unpack(x[2], 2)}; env[name] = function(...) local e, r = newenv(env, params, {...}) for i = 3, #x do r = eval(x[i], e) end return r end else env[x[2]] = eval(x[3], env) end return x[2] end,
    ["set!"] = function(x, env) lookupset(env, x[2], eval(x[3], env)) return true end,
    lambda = function(x, env) return function(...) local e, r = newenv(env, x[2], {...}) for i = 3, #x do r = eval(x[i], e) end return r end end,
    let = function(x, env) local e = newenv(env) for _, b in ipairs(x[2]) do e[b[1]] = eval(b[2], env) end local r for i = 3, #x do r = eval(x[i], e) end return r end,
    begin = function(x, env) local r for i = 2, #x do r = eval(x[i], env) end return r end,
    ["while"] = function(x, env) while eval(x[2], env) do for i = 3, #x do eval(x[i], env) end end return false end,
    cond = function(x, env) for i = 2, #x do if x[i][1] == Sym["else"] or eval(x[i][1], env) then return eval(x[i][2], env) end end return false end,
  }
  function eval(x, env)
    if type(x) ~= "table" then return x end
    if x.name then local v = env[x]; if v == nil then error("undefined " .. x.name, 0) end return v end
    local head = x[1]
    local sp = type(head) == "table" and head.name and special[head.name]
    if sp then return sp(x, env) end
    local f, args = eval(head, env), {}
    for i = 2, #x do args[i - 1] = eval(x[i], env) end
    if type(f) ~= "function" then error("not a function: " .. tostring(f), 0) end
    return f(table.unpack(args, 1, #x - 1))
  end
  local function fmt(v) if type(v) == "table" and not v.name then local r = {} for i, e in ipairs(v) do r[i] = fmt(e) end return "(" .. table.concat(r, " ") .. ")" end return tostring(v) end
  local G = newenv()
  for k, f in pairs{["+"] = function(...) local s = 0 for _, v in ipairs{...} do s = s + v end return s end, ["-"] = function(a, b) return b and a - b or -a end, ["*"] = function(...) local s = 1 for _, v in ipairs{...} do s = s * v end return s end, ["/"] = function(a, b) return a / b end,
    ["<"] = function(a, b) return a < b end, ["="] = function(a, b) return a == b end, mod = function(a, b) return a % b end, list = function(...) return {...} end, car = function(l) return l[1] end, cdr = function(l) return {table.unpack(l, 2)} end, cons = function(a, l) return {a, table.unpack(l)} end, ["null?"] = function(l) return #l == 0 end, length = function(l) return #l end} do G[Sym[k]] = f end
  local program = [[
    (define (fact n) (if (< n 2) 1 (* n (fact (- n 1))))) (fact 15)
    (define (fib n) (if (< n 2) n (+ (fib (- n 1)) (fib (- n 2))))) (fib 15)
    (define (map f l) (if (null? l) '() (cons (f (car l)) (map f (cdr l))))) (map (lambda (x) (* x x 0.5)) '(1 2 3 4 5))
    (define counter (let ((n 0)) (lambda () (set! n (+ n 1)) n))) (counter) (counter)
    (define i 0) (define s 0) (while (< i 200) (set! i (+ i 1)) (cond ((= (mod i 3) 0) (set! s (+ s i))) (else (set! s (- s 1))))) s
    (define (compose f g) (lambda (x) (f (g x)))) ((compose fact (lambda (x) (+ x 1))) 5) (length '(a (b c) "d")) '(a (b c) "d") (undefined-thing 1) (1 2) (car (quote ()) )]]
  local out = {} for x in parse(program) do local ok, v = pcall(eval, x, G); out[#out + 1] = fmt(v) end print(table.concat(out, " ")); print(pcall(parse "(a (b)"), pcall(parse ")"))
end

-- expressions compiled to a stack machine; the machine has a loop with a chain of ifs and one with a table of functions
do
  local PREC = {["+"] = 1, ["-"] = 1, ["*"] = 2, ["/"] = 2, ["%"] = 2, ["^"] = 4}
  local function compile(src)
    local code, toks, p = {}, {}, 1
    for sp, w in src:gmatch "(%s*)([%w.]+)" do end
    local i = 1 while i <= #src do local s, e = src:find("^%s*[%d.]+", i); if not s then s, e = src:find("^%s*%a%w*", i) end if not s then s, e = src:find("^%s*[-+*/%%^()=;,]", i) end if not s then error("bad char at " .. i, 0) end toks[#toks + 1] = src:sub(s, e):match "%S+"; i = e + 1 end
    local expr
    local function atom() local t = toks[p]; p = p + 1 if t == "(" then expr(0); if toks[p] ~= ")" then error("')' expected", 0) end p = p + 1 elseif t == "-" then expr(3); code[#code + 1] = {"neg"} elseif t and tonumber(t) then code[#code + 1] = {"push", tonumber(t)} elseif t and t:match "^%a" then code[#code + 1] = {"load", t} else error("unexpected " .. tostring(t), 0) end end
    function expr(min) atom() while true do local op = toks[p]; local pr = PREC[op]; if not pr or pr < min then return end p = p + 1; expr(op == "^" and pr or pr + 1); code[#code + 1] = {op} end end
    while toks[p] do if toks[p + 1] == "=" then local n = toks[p]; p = p + 2; expr(0); code[#code + 1] = {"store", n} else expr(0) end if toks[p] == ";" then p = p + 1 elseif toks[p] then error("unexpected " .. toks[p], 0) end end
    return code
  end
  local function run1(code, env) local st, n = {}, 0 for pc = 1, #code do local ins = code[pc]; local op = ins[1] if op == "push" then n = n + 1; st[n] = ins[2] elseif op == "load" then n = n + 1; st[n] = env[ins[2]] elseif op == "store" then env[ins[2]] = st[n]; n = n - 1 elseif op == "neg" then st[n] = -st[n] else local b, a = st[n], st[n - 1]; n = n - 1; if op == "+" then a = a + b elseif op == "-" then a = a - b elseif op == "*" then a = a * b elseif op == "/" then a = a / b elseif op == "%" then a = a % b else a = a ^ b end st[n] = a end end return st[n] end
  local ops = {push = function(s, x) s[#s + 1] = x end, load = function(s, x, e) s[#s + 1] = e[x] end, store = function(s, x, e) e[x] = table.remove(s) end, neg = function(s) s[#s] = -s[#s] end} for _, o in ipairs{"+", "-", "*", "/", "%", "^"} do ops[o] = load("return function(s) local b = table.remove(s); s[#s] = s[#s] " .. o .. " b end")() end
  local function run2(code, env) local s = {} for _, ins in ipairs(code) do ops[ins[1]](s, ins[2], env) end return s[#s] end
  for _, src in ipairs{"1 + 2 * 3", "(1 + 2) * 3 - -4", "2 ^ 3 ^ 2", "x = 5; y = x * x - 1; y % 7 + x / 2", "-2 ^ 2", "10 - 4 - 3", "1.5 * (2 + z)", "1 +", "(1", "1 $ 2", "a = 1 2"} do
    local ok, code = pcall(compile, src); if not ok then print(src, code) else local a, b for _ = 1, 30 do a, b = L.show(pcall(run1, code, {z = 4})), L.show(pcall(run2, code, {z = 4})) end print(src, #code, a, (b:gsub('".*', "error"))) end
  end
end

-- Brainf***: direct, and translated to Lua
do
  local hello = "++++++++[>++++[>++>+++>+++>+<<<<-]>+>+>->>+[<]<-]>>.>---.+++++++..+++.>>.<-.<.+++.------.--------.>>+.>++."
  local function interp(src, input) local jump, st = {}, {} for i = 1, #src do local c = src:sub(i, i) if c == "[" then st[#st + 1] = i elseif c == "]" then local j = table.remove(st); jump[i], jump[j] = j, i end end
    local mem, p, i, out, inp, steps = {}, 0, 1, {}, 0, 0
    while i <= #src do steps = steps + 1; local c = src:byte(i) if c == 43 then mem[p] = ((mem[p] or 0) + 1) & 255 elseif c == 45 then mem[p] = ((mem[p] or 0) - 1) & 255 elseif c == 62 then p = p + 1 elseif c == 60 then p = p - 1 elseif c == 46 then out[#out + 1] = string.char(mem[p] or 0) elseif c == 44 then inp = inp + 1; mem[p] = input:byte(inp) or 0 elseif c == 91 then if (mem[p] or 0) == 0 then i = jump[i] end elseif c == 93 then if (mem[p] or 0) ~= 0 then i = jump[i] end end i = i + 1 end
    return table.concat(out), steps end
  local function translate(src) local t = {"local input = ...; local m, p, o, n = setmetatable({}, {__index = function() return 0 end}), 0, {}, 0"} for s in src:gmatch "%++" do end for c, run in (function() local i = 1 return function() local c = src:sub(i, i); if c == "" then return end local e = c:find "[-+<>]" and select(2, src:find("^%" .. c .. "+", i)) or i; local n = e - i + 1; i = e + 1; return c, n end end)() do t[#t + 1] = ({["+"] = "m[p] = (m[p] + " .. run .. ") & 255", ["-"] = "m[p] = (m[p] - " .. run .. ") & 255", [">"] = "p = p + " .. run, ["<"] = "p = p - " .. run, ["."] = "o[#o + 1] = string.char(m[p])", [","] = "n = n + 1; m[p] = input:byte(n) or 0", ["["] = "while m[p] ~= 0 do", ["]"] = "end"})[c] end t[#t + 1] = "return table.concat(o)" return assert(load(table.concat(t, "\n"))) end
  print(interp(hello)); io.write(translate(hello)(), interp(",[.,]", "echo"), translate(",>,<[->+<]>.")("!A"), "\n")
end

-- a matcher of regular expressions by recursion over closures, against Lua's patterns
do
  local function compile(re)
    local p = 1; local alt
    local function atom() local c = re:sub(p, p); p = p + 1 if c == "(" then local a = alt(); p = p + 1; return a elseif c == "." then return function(s, i, k) if i <= #s then return k(i + 1) end end elseif c == "[" then local e = re:find("]", p, true); local set = {} for ch in re:sub(p, e - 1):gmatch "." do set[ch] = true end p = e + 1; return function(s, i, k) if set[s:sub(i, i)] then return k(i + 1) end end end return function(s, i, k) if s:sub(i, i) == c then return k(i + 1) end end end
    local function piece() local a = atom(); local c = re:sub(p, p) if c == "*" then p = p + 1; local function star(s, i, k) return a(s, i, function(j) if j > i then return star(s, j, k) end end) or k(i) end return star elseif c == "+" then p = p + 1; local function star(s, i, k) return a(s, i, function(j) if j > i then return star(s, j, k) end end) or k(i) end return function(s, i, k) return a(s, i, function(j) return star(s, j, k) end) end elseif c == "?" then p = p + 1; return function(s, i, k) return a(s, i, k) or k(i) end end return a end
    local function seq() local r while p <= #re and not re:sub(p, p):find "[|)]" do local b = piece(); if r then local a = r; r = function(s, i, k) return a(s, i, function(j) return b(s, j, k) end) end else r = b end end return r or function(s, i, k) return k(i) end end
    function alt() local a = seq() while re:sub(p, p) == "|" do p = p + 1; local b, a1 = seq(), a; a = function(s, i, k) return a1(s, i, k) or b(s, i, k) end end return a end
    local m = alt(); return function(s) return m(s, 1, function(i) if i == #s + 1 then return true end end) or false end
  end
  for _, c in ipairs{{"a*b", "aaab", "b", "aac"}, {"(ab|cd)+e?", "abcdab", "abe", "e", "abcde"}, {"[0123456789]+(.[05])?", "12", "12.5", "12.3", ""}, {"(a|b)*abb", "abababb", "abab", ("ab"):rep(30) .. "b"}, {"x?y?z?", "", "xz", "zx"}} do local m, r = compile(c[1]), {} for _ = 1, 10 do for i = 2, #c do r[i - 1] = tostring(m(c[i])) end end print(c[1], table.concat(r, " ")) end
end

-- Forth with words defined at run time
do
  local st, out, words, dict = {}, {}, {}, {} local function push(v) st[#st + 1] = v end local function pop() local v = st[#st]; if v == nil then error("stack underflow", 0) end st[#st] = nil; return v end
  dict["+"] = function() push(pop() + pop()) end; dict["*"] = function() push(pop() * pop()) end; dict["-"] = function() local b = pop(); push(pop() - b) end; dict.dup = function() local a = pop(); push(a); push(a) end; dict.swap = function() local b, a = pop(), pop(); push(b); push(a) end; dict.over = function() push(st[#st - 1]) end; dict.drop = pop; dict["."] = function() out[#out + 1] = tostring(pop()) end; dict["="] = function() push(pop() == pop() and -1 or 0) end; dict["<"] = function() local b = pop(); push(pop() < b and -1 or 0) end
  local function run(src) local toks, i = {}, 1 for w in src:gmatch "%S+" do toks[#toks + 1] = w end
    local function block(stop) local b = {} while toks[i] and not stop[toks[i]] do local w = toks[i]; i = i + 1 if w == "if" then local y = block{["else"] = 1, ["then"] = 1}; local n if toks[i] == "else" then i = i + 1; n = block{["then"] = 1} end i = i + 1; b[#b + 1] = function() if pop() ~= 0 then y() elseif n then n() end end elseif w == "begin" then local body = block{["until"] = 1}; i = i + 1; b[#b + 1] = function() repeat body() until pop() ~= 0 end elseif w == ":" then local name = toks[i]; i = i + 1; local body = block{[";"] = 1}; i = i + 1; dict[name] = body elseif tonumber(w) then local v = tonumber(w); b[#b + 1] = function() push(v) end else b[#b + 1] = function() local f = dict[w]; if not f then error("? " .. w, 0) end f() end end end return function() for k = 1, #b do b[k]() end end end
    block{}() end
  print(pcall(run, ": sq dup * ; 5 sq . : fact dup 2 < if drop 1 else dup 1 - fact * then ; 10 fact . 0 begin 1 + dup sq over + . dup 9 = until . 2.5 2 * . nope"), table.concat(out, " ")); print(pcall(run, "drop drop"))
end

-- a tokenizer of Lua, on this file
do
  local kw = {} for w in ("and break do else elseif end false for function goto if in local nil not or repeat return then true until while"):gmatch "%a+" do kw[w] = true end
  local function tokens(src)
    local i, line, count = 1, 1, {}
    local function add(k) count[k] = (count[k] or 0) + 1 end
    while i <= #src do
      local c = src:sub(i, i)
      if c:find "%s" then if c == "\n" then line = line + 1 end i = i + 1
      elseif c:find "[%a_]" then local w = src:match("^[%w_]+", i); add(kw[w] and w or "name"); i = i + #w
      elseif c:find "%d" then local w = src:match("^0[xX][%x.]+", i) or src:match("^[%d.]+[eE]?[%d]*", i); add "number"; i = i + #w
      elseif src:find("^%-%-", i) then local e = src:find("\n", i, true) or #src + 1; add "comment"; i = e
      elseif src:find("^%[=*%[", i) then local eq = src:match("^%[(=*)%[", i); local _, e = src:find("]" .. eq .. "]", i, true); add "long"; for _ in src:sub(i, e):gmatch "\n" do line = line + 1 end i = e + 1
      elseif c == '"' or c == "'" then local j = i + 1 while src:sub(j, j) ~= c do if src:sub(j, j) == "\\" then j = j + 1 end j = j + 1 end add "string"; i = j + 1
      else local op = src:match("^%.%.%.", i) or src:match("^[=~<>]=", i) or src:match("^%.%.", i) or src:match("^//", i) or src:match("^::", i) or c; add(op); i = i + #op end
    end
    return count, line
  end
  local src = [==[local x <const> = 0x1F -- comment
    if x ~= 3.5e2 and not (x >= 2) then print("a\"b", 'c', [[long
    string]], ...) end goto done ::done:: return x // 2 .. "" ]==]
  local c, line = tokens(src:rep(20)); local ks = {} for k, v in pairs(c) do ks[#ks + 1] = k .. ":" .. v end table.sort(ks); print(line, table.concat(ks, " "))
end
