-- "\0" out of a string must not take the place of "" in the cache for strings
-- from C ('luaS_new', t2.char.zero); its place there is the address modulo 128 (or
-- less): 128 empty ones, 9 bytes apart
if not arg[1] then
  local names = {}
  for i = 100, 227 do names[#names + 1] = "EMPT" .. i .. "=" end
  local p = io.popen("env " .. table.concat(names, " ") .. " '" .. arg[-1] ..
                     "' '" .. arg[0] .. "' run")
  io.write(p:read("a")); p:close()
  return
end
local s, n = ("\0"):rep(20), 0
for r = 1, 100 do
  for i = 1, #s do if s:sub(i, i) == "\0" then n = n + 1 end end
end
local bad = 0
for i = 100, 227 do
  for j = 1, #s do if s:sub(j, j) ~= "\0" then bad = bad + 1 end end
  if os.getenv("EMPT" .. i) ~= "" then bad = bad + 1 end
end
print(n, bad)
