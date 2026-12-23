-- The parser and the lexer: what they refuse, with their messages, and forms
-- that are allowed but rare.
local L = dofile "../_lib.lua"
local function chk(s, name)
  local f, e = load(s, name or "=s")
  print(f and "ok" or e)
end
for s in ([=====[
x = = 1|x = |= 1|x.1 = 2|x y|f(|f(1,)|f)|local 1|local x.y = 1|local function f.g() end|function f:g.h() end|function 1() end|a, b + 1 = 1, 2
f() = 1|(a) = 1|(a).b = 1|a.b:c = 1|a:b|a:b.c()|if x|if x then|if x then else elseif|while x|while x do|repeat|repeat until|for|for i|for i =|for i = 1
for i = 1, 2, 3, 4 do end|for a.b in x do end|for i, j = 1, 2 do end|for i in x|do|end|return 1; x = 1|return return|break|goto|goto 1|goto nowhere|::a:: ::a::|::a
do goto l1 end; local a; ::l1:: print(a)|goto l1; local a; ::l1:: a = 1|repeat goto c; local x; ::c:: until x|while true do break break end return 1|::a:: do ::a:: end
local x <const> = 1; x = 2|local x <const> = 1; local function f() x = 2 end|local x <foo> = 1|local x <close>, y <close> = 1, 2|local x <const|local <const> x = 1; x = 3|local <close> a, b = 1, 2
local function f(...) return function() return ... end end|return ...|function f(..., a) end|function f(a, ...) end|function f(a, a) end|function f(a,) end|function f(1) end|function f(...t) t = 1 end|function f(...t) return t.n, ... end|function f(...t end
{}|{1, 2|x = {1, 2|x = {a = 1, [1] = 2, 3;}|x = {[1] 2}|x = {a.b = 1}|x = {,}|x = {;}|x = {1,,2}|x = 'abc|x = "abc|x = 'a\qb'|x = '\300'|x = '\xg1'|x = '\x1'|x = '\u{110000000}'|x = '\u{zz}'|x = '\u123'|x = '\u{12'|x = '\z   abc'
x = [[abc|x = [=[abc]]|x = [==abc|--[[ abc|--[==[ ]] ]=]|x = 1..2|x = 1...2|x = 0x|x = 0xg|x = 1e|x = 1e+|x = 0x1p|x = 3x|x = 1.2.3|x = 0x.p1|x = .5 + 5.|x = 0x.8p1|x = 0xA.8|x = 1__2|x = @|x = $|x = a!b|x = a ! b|x = `a`|x = a ? b|x = \|x = "a" "b"
f "a" "b" {1} [[x]]|f{a}{b}.c:d "x" = 1|x = #|x = not|x = -|x = a and|x = a or or b|x = a < < b|x = a <= b == c|x = (1|x = ()|x = (1, 2)|x = a.|x = a:|x = a[|x = a[1|x = a[]|x = function|x = function(a|x = function() |x = function f() end|and = 1|x.and = 1|x:end()|goto = 1|goto continue
global x; x = 1|global x; y = 1|global <const> x; x = 1|global *; y = 1|global <const> *; y = 1|global <const> print; print(1)|global function f() end; f()|global x, y <const>; y = 1|global x = 1; x = 2|global x <close>|global|global 1|global none; print(1)|global *, x|global <foo> *|do global x end; y = 1|global = 1; x = global
local x <const> = 5; return x + 1, -x, x .. "", {[x] = x}|local x <const> = nil; return x|local x <const> = "s"; return #x, x.len|local x <const> = 2^53; return x|local a <const>, b = 1, 2; b = a|for i = 1, 2 do i = 3 end|for k in x do k = 1 end|local t <const> = {}; t.x = 1; t = 2
]=====]):gmatch "[^|\n]+" do
  io.write(("%-70s "):format(s)); chk(s)
end
-- where the error is: names of chunks, lines, tokens that are long or not printable
chk("\n\n\nx = \n = 2", "@file.lua"); chk("x = }", "return x = }"); chk("x = }", "=(name)"); chk("x = }", "@" .. ("dir/"):rep(30) .. "f.lua")
chk("x = }\ny = 1", "x = }\ny = 1"); chk("x = }", "=" .. ("n"):rep(100)); chk(("x = 1 "):rep(30) .. "}", ("x = 1 "):rep(30) .. "}")
chk("x = '" .. ("a"):rep(200)); chk("x = \1"); chk("x = \200"); chk("x = '\n'"); chk("x = '\\\r\n' ]"); chk("x = " .. ("("):rep(300) .. "1")
chk(("("):rep(190) .. "1" .. (")"):rep(190)); chk("return " .. ("("):rep(190) .. "1" .. (")"):rep(190)); chk("return " .. ("{"):rep(250) .. ("}"):rep(250))
chk(("do "):rep(250) .. ("end "):rep(250)); chk("return " .. ("-"):rep(1) .. (" - "):rep(250) .. "1"); chk("x = a" .. (".. a"):rep(250)); chk("#!shebang\nx = 1"); chk("\27Lua")
chk("goto l\nlocal x\n::l::\nx = 1"); chk("do goto e end\n::e::"); chk("if x then goto e end\nlocal y\n::e::"); chk("if x then goto e end\nlocal y\n::e:: ;;; ::f::\n")
chk("break", "=x"); chk("while x do local function f() break end end"); chk("for i = 1, 2 do ::a:: end goto a"); chk("local x <close> = 1 goto e; ::e::")
-- limits
local function rep(f, n, sep) local t = {} for i = 1, n do t[i] = f(i) end return table.concat(t, sep or "") end
chk(rep(function(i) return "local a" .. i .. "\n" end, 200)); chk(rep(function(i) return "local a" .. i .. "\n" end, 201))
chk("local function f() " .. rep(function(i) return "local a" .. i .. "\n" end, 201) .. " end")
chk("local a = {" .. rep(function(i) return "x" .. i end, 260, ",") .. "}")
chk("f(" .. rep(function(i) return "x" .. i end, 260, ",") .. ")"); chk("local x = f(" .. rep(function(i) return "f(" end, 100) .. rep(function() return ")" end, 100) .. ")")
chk(rep(function(i) return "local a" .. i .. "\n" end, 150) .. "local function g() local x " .. rep(function(i) return "local b" .. i .. "\n" end, 150) .. "return function() return " ..
  rep(function(i) return "a" .. i end, 150, "+") .. "+" .. rep(function(i) return "b" .. i end, 110, "+") .. " end end")
-- readers given in pieces, with errors; modes; environments
local function pieces(t) local i = 0 return function() i = i + 1 return t[i] end end
L.try(load, pieces{"return ", "1", " + ", "41"}); L.p(load(pieces{"return ", "1", " + ", "41"})()); L.p(load(pieces{"x", "", "y = }"}, "=p")); L.try(load, pieces{"return 1", {}}, "=p")
L.try(load, function() error "reader" end); L.p(load("return 1", "=m", "b")); L.p(load(string.dump(function() end), "=m", "t")); L.p(load("x = 1", "=m", "q")); L.p(load(""))
local env = {}; load("a = 1; local function f() b = a + 1 end f()", "=e", "t", env)(); L.p(env.a, env.b); L.try(load("return x.y", "=e", "t", nil)); L.try(load("a.b.c = 1", "=e", "t", {a = {}}))
-- escapes and numerals that are right
L.p("\a\b\f\n\r\t\v\\\"\'\065\x41\u{41}\u{7FF}\u{FFFF}\u{10FFFF}\u{7FFFFFFF}\z
     end", '\0001', "a\
b", [[
first]], [==[]]]=]]==], "\u{0}")
L.p(0x10, 0xffffffffffffffff, 0x1ffffffffffffffff, 9223372036854775807, 9223372036854775808, 1e1, .5, 5., 0x.8, 0x8., 0x1p4, 0xA.8p-1, 1E+2, 3e-2, 0x7fffffffffffffff, 1e400, 100000000000000000000)
L.p(#"\
", 1 --[[ in ]] + --[==[ side
]==] 2) -- end
;;; local a <const>, b <close> = 1, nil; L.p(a, b)
do local t = {g = {}}; function t.g.h() return 1 end function t.g:m(x) return self == t.g, x end L.p(t.g.h(), t.g:m(2)) end
