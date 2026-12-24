-- shared by the mm_* cases (behaviour of metamethods that are Lua functions):
--   hot(name, f [, n])  runs f(it) n times (default 60, enough to compile it)
--                       and prints its results each time they change
--   forms               every operation that calls a metamethod, as a loop:
--                       {name = , ev = event, src = expression or statement}
--   make(form, o, p)    a new function (so with sites of its own) that does
--                       the operation 'n' times on 'o' (and 'p') and returns
--                       the last result; its chunk is called "=<name>"
local M = {}

function M.str (...)
  local r = table.pack(...)
  for i = 1, r.n do
    local v = r[i]
    local t = type(v)
    r[i] = (t == "table" or t == "function" or t == "thread") and t
           or tostring(v)
  end
  return table.concat(r, " ", 1, r.n)
end

function M.hot (name, f, n)
  local last
  for it = 1, n or 60 do
    local s = M.str(pcall(f, it))
    if s ~= last then print(name .. (it > 1 and " [" .. it .. "]" or ""), s) end
    last = s
  end
end

M.forms = {}
local function add (ev, list)
  for _, e in ipairs(list) do
    M.forms[#M.forms + 1] = {name = e[1], ev = ev, src = e[2], stat = e[3],
                             env = e.env}
  end
end
add("__index", {{"field", "o.x"}, {"key", "o[k]"}, {"int", "o[3]"},
  {"var", "o[i]"}, {"global", "gx", env = true}, {"selfkey", "o:m()", false}})
add("__newindex", {{"setfield", "o.x = i", true}, {"setkey", "o[k] = i", true},
  {"setint", "o[3] = i", true}, {"setglobal", "gx = i", true, env = true}})
add("__add", {{"add", "o + p"}, {"addi", "o + 1"}, {"iadd", "1 + o"},
  {"addk", "o + 1000"}, {"addnum", "o + i"}, {"numadd", "i + o"}})
add("__sub", {{"sub", "o - p"}, {"subi", "o - 1"}, {"isub", "1 - o"}})
add("__mul", {{"mul", "o * p"}, {"mulk", "o * 2.5"}, {"kmul", "2 * o"}})
add("__div", {{"div", "o / p"}, {"divk", "o / 2"}})
add("__mod", {{"mod", "o % 3"}})
add("__idiv", {{"idiv", "o // 3"}})
add("__pow", {{"pow", "o ^ 2"}})
add("__band", {{"band", "o & 7"}, {"kband", "7 & o"}})
add("__bor", {{"bor", "o | p"}})
add("__bxor", {{"bxor", "o ~ 5"}})
add("__shl", {{"shl", "o << 1"}, {"kshl", "1 << o"}})
add("__shr", {{"shr", "o >> 1"}})
add("__unm", {{"unm", "-o"}})
add("__bnot", {{"bnot", "~o"}})
add("__len", {{"len", "#o"}})
add("__concat", {{"concat", "o .. p"}, {"concats", "o .. 'z'"},
  {"sconcat", "'a' .. o"}, {"concat5", "'a' .. i .. o .. 'c' .. i"}})
add("__eq", {{"eq", "o == p"}, {"ne", "o ~= p"}})
add("__lt", {{"lt", "o < p"}, {"gt", "o > p"}, {"lti", "o < 1"},
  {"ilt", "1 < o"}, {"ltf", "o < 2.0"}, {"fgt", "2.0 > o"}, {"ltk", "o < 1000"}})
add("__le", {{"le", "o <= p"}, {"ge", "o >= p"}, {"lei", "o <= 1"},
  {"ile", "1 <= o"}, {"nle", "not (o <= p)"}})
add("__call", {{"call", "o(i)"}, {"call0", "o()"}, {"callstat", "o(i, k)", true}})

function M.make (form, o, p, k)
  local src
  if form.stat then
    src = "local o, p, k, n = ...\nfor i = 1, n do\n" .. form.src ..
          "\nend\nreturn 'done'"
  else
    src = "local o, p, k, n = ...\nlocal r\nfor i = 1, n do\nr = " .. form.src ..
          "\nend\nreturn r"
  end
  local f = assert(load(src, "=" .. form.name, "t", form.env and o or _G))
  return function (n) local r = f(o, p, k or "key", n) return r end
end

return M
