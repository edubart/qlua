-- The Teal compiler (typed Lua): parses, checks and translates typed programs.
package.path = "../_vendor/teal/?.lua;" .. package.path
local tl = require "tl"

local function run(name, src)
  print("== " .. name)
  local r = tl.process_string(src, false, tl.init_env(false, "off", "5.4"), name)
  local lines = {}   -- (in no fixed order)
  for _, k in ipairs{"syntax_errors", "type_errors", "warnings"} do
    for _, e in ipairs(r[k] or {}) do
      lines[#lines + 1] = ("%s %4d %4d %s"):format(k, e.y, e.x, e.msg)
    end
  end
  table.sort(lines)
  print(table.concat(lines, "\n"))
  if #(r.syntax_errors or {}) > 0 then return end
  local code = tl.pretty_print_ast(r.ast, "5.4")
  print(code)
  if #(r.type_errors or {}) == 0 then
    local f, err = load(code, "=" .. name)
    if f then print(pcall(f)) else print("load", err) end
  end
end

local good = [[
local type Visitor = function(string, integer): boolean
local enum Kind "leaf" "node" end
local record Tree<T>
  kind: Kind
  value: T
  left: Tree<T>
  right: Tree<T>
  count: integer
end
local function leaf<T>(v: T): Tree<T>
  local t: Tree<T> = { kind = "leaf", value = v, count = 1 }
  return t
end
local function node<T>(l: Tree<T>, r: Tree<T>): Tree<T>
  local t: Tree<T> = { kind = "node", left = l, right = r, count = l.count + r.count }
  return t
end
local function walk<T>(t: Tree<T>, f: function(T))
  if t.kind == "leaf" then f(t.value) else walk(t.left, f); walk(t.right, f) end
end
local function build(lo: integer, hi: integer): Tree<integer>
  if lo == hi then return leaf(lo) end
  local mid = (lo + hi) // 2
  return node(build(lo, mid), build(mid + 1, hi))
end
local t = build(1, 200)
local sum = 0
walk(t, function(v: integer) sum = sum + v end)
print(t.count, sum)

local record Stack
  items: {string}
end
function Stack.new(): Stack
  return setmetatable({ items = {} }, { __index = Stack })
end
function Stack:push(s: string) table.insert(self.items, s) end
function Stack:pop(): string return table.remove(self.items) end
local s = Stack.new()
for _, w in ipairs({ "a", "b", "c" }) do s:push(w) end
print(s:pop() .. s:pop(), #s.items)

local type Num = number | string
local function tonum(x: Num): number
  if x is string then return tonumber(x) else return x end
end
print(tonum("0x10"), tonum(2.5))
local map: {string:{integer}} = { x = { 1, 2 }, y = { 3 } }
local keys: {string} = {}
for k in pairs(map) do keys[#keys + 1] = k end
table.sort(keys, function(a: string, b: string): boolean return a > b end)
print(table.concat(keys, ","))
local const <const> = 10
for i = 1, 3 do
  if i == 2 then goto next end
  print(i << 2, i // 1, const)
  ::next::
end
]]
run("good.tl", good)

local bad = [[
local record Point x: number y: number end
local p: Point = { x = 1, y = "2" }
local q: Point = { z = 3 }
local function f(a: number, b: string): string return a + 1 end
f("x", 2)
local n: integer = 1.5
p.w = 3
local unused = p.x .. 5
for i = 1, 10 do local s: string = i end
return g(1), f(1)
]]
run("bad.tl", bad)
run("syntax.tl", "local x: = 1\nif x then return end end\nlocal function (a) end")
run("lexer.tl", "local s = 'abc\nlocal y = 0x\nlocal z = 1e+")
-- a longer program: many functions, so that the checker gets hot
local parts = {}
for i = 1, 60 do
  parts[#parts + 1] = (([[
local n$ = $ < 10
local record R$ name: string size: integer next: R$ end
local function make$(n: integer): R$
  local r: R$ = { name = "r" .. n, size = n }
  if n > 0 then r.next = make$(n - 1) end
  return r
end
local function total$(r: R$): integer
  local s = 0
  while r do s = s + r.size; r = r.next end
  if s > 1000 and n$ then s = -s elseif s == 7 then print("seven", s) end
  return s
end
]]):gsub("%$", i))
end
parts[#parts + 1] = "print(total1(make1(10)), total30(make30(30)))"
run("long.tl", table.concat(parts))
