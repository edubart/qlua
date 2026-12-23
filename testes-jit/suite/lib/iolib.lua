-- Files: every read format, seek, buffering, lines, errors.  Its files are
-- made by os.tmpname and removed.
local L = dofile "../_lib.lua"
local case, p = L.case, L.p
local name = os.tmpname()
local function clean(s)   -- (its name as it is, and as %q writes it, on Windows)
  for _, n in ipairs{name, (name:gsub("\\", "\\\\"))} do s = tostring(s):gsub(n:gsub("%p", "%%%0"), "TMP") end
  return L.strip(s)
end
local function try(f, ...) print(clean(L.show(pcall(f, ...)))) end
local function put(s, mode) local f = assert(io.open(name, mode or "w")); assert(f:write(s)); f:close() end
local function get() local f = assert(io.open(name, "rb")); local s = f:read "a"; f:close(); return s end
put "line one\nline two\n\nline four"
case("read", function(i)
  local f = io.open(name)
  local r = {f:read(), f:read "L", f:read(0), f:read "l", f:read(4), f:read "a", f:read "a", f:read(0), f:read "l", f:read(5)}
  f:close(); for k = 1, 10 do r[k] = tostring(r[k]) end return table.concat(r, "|")
end)
case("lines", function(i) local r = {} for l in io.lines(name) do r[#r + 1] = l end for a, b in io.lines(name, 3, "l") do r[#r + 1] = a .. "+" .. tostring(b) end for l in io.lines(name, "L") do r[#r + 1] = #l end return table.concat(r, "|") end)
put "12 0x1F -3.5 1e2 .5 +7 nan 99999999999999999999 0x.8p1 - 5x 1e+ 12"
case("numbers", function(i) local f, r = io.open(name), {} for k = 1, 9 do local n = f:read "n"; r[k] = L.show(n); if not n then f:read(3) end end local rest = f:read "a"; f:close(); return table.concat(r, " "), rest end)
put(("1"):rep(250) .. " 5"); do local f = io.open(name); p(f:read "n", f:read "a"); f:close() end
case("seek", function(i)
  put "0123456789"; local f = io.open(name, "r+"); local a, b, c, d = f:seek(), f:seek("set", 3), f:read(2), f:seek "cur"; local e = f:seek("end", -2); local g = f:read(5)
  f:seek("set", 0); f:write "ab"; f:seek("cur", 1); f:write "cd"; f:close(); return a, b, c, d, e, g, get()
end)
case("append", function(i) put "x"; put("y", "a"); local f = io.open(name, "a+"); f:write "z"; f:seek "set"; local s = f:read "a"; f:close(); return s, get() end)
case("write", function(i) local f = io.open(name, "wb"); assert(f == f:write(1, " ", 2.5, "\0", "\n") and f:setvbuf("full", 64) and f:setvbuf "no" and f:setvbuf("line")); f:write(("z"):rep(200)); f:flush(); local n = #get(); f:close(); return n end)
case("big", function(i) if i > 3 then return end local t = {} for k = 1, 3000 do t[k] = "row " .. k .. ("."):rep(k % 90) end put(table.concat(t, "\n") .. "\n"); local n, h = 0, 0 for l in io.lines(name) do n = n + 1; h = (h * 31 + #l) % 1000003 end local f = io.open(name); local c = 0 while true do local s = f:read(777) if not s then break end c = c + #s end f:close(); return n, h, c end)
-- default files, types, closed files, methods on wrong things
do
  put "in1\nin2\n"; local old = io.input(); io.input(name); p(io.read(), io.read "l", io.read "l", io.type(io.input())); io.close(io.input()); try(io.read); io.input(old)
  local oldo = io.output(); io.output(name); io.write("out", 1); io.close(); try(io.write, "x"); io.output(oldo); p(get()); local n = 0 for l in io.lines(name, 1) do n = n + 1 end p(n)
end
local f = io.open(name); p(io.type(f), io.type(1), io.type {}, clean(f), getmetatable(f).__name); f:close(); p(io.type(f), tostring(f)); try(f.read, f); try(f.close, f); try(f.seek, f); try(function() return f:lines() end); try(function() for l in f:lines() do end end)
f = io.open(name); try(f.read, f, "x"); try(f.read, f, "*l"); try(f.read, f, {}); try(f.seek, f, "bad"); try(f.seek, f, "set", 1.5); try(f.seek, f, "set", -5); try(f.write, f, "x"); try(f.write, f, {}); try(f.setvbuf, f, "x"); try(f.lines, f, "q"); f:close()
f = io.open(name, "w"); try(f.read, f); try(f.read, f, 0); try(f.read, f, "n"); f:close(); try(io.open, name, "rw"); try(io.open, name, "z"); p(io.open("/no/such/dir/x")); p(io.open("/no/such/dir/x", "w")); try(io.lines, "/no/such/file"); try(io.input, "/no/such/file"); try(io.close, 5); try(f.read); try(f.read, {})
do local g <close> = io.open(name); local it = g:lines(); it() end; do local ok, e = pcall(function() local g <close> = io.open(name); error "in block" end) p(ok, e) end
case("iterclose", function(i) put "a\nb\nc"; local n = 0 for l in io.lines(name) do n = n + 1; if n == 2 then break end end local a, b, c, d = io.lines(name); d:close(); return n, type(a), b, c, io.type(d) end)
try(function() for l in io.lines(name, "n", "l") do p(l) end end); do put "1 2 3"; local s = 0 for n in io.lines(name, "n") do s = s + n end p(s) end
f = io.tmpfile(); f:write "tmp"; f:seek "set"; p(f:read "a", io.type(f)); f:close(); f = io.open(name); f = nil; collectgarbage()
io.stderr:write "to stderr\n"; p(io.stdin:read(0), io.read "a", io.type(io.stdout)); p(io.open(name, "r"):close()); try(io.lines, name, table.unpack({}, 1, 260)); collectgarbage(); p(os.remove(name)); print(clean(select(2, os.remove(name)))); print(clean(select(2, io.open(name))))
