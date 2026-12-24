-- regions: hooks set by a callee in the middle of an iteration (line, call,
-- count: every event and the locals it sees), debug.setlocal and getlocal on
-- the frame of the region, errors and other types from a callee, a hook set
-- from outside a suspended coroutine.
local log = {}
local function P(...) local t = table.pack(...) for i = 1, t.n do t[i] = type(t[i])=="table" and "T" or tostring(t[i]) end log[#log+1] = table.concat(t, " ") end
local function leaf(a, b) local z = a + b
  return z * 2 end
local act = {}
local function X(k, i) local f = act[k] if f then return f(i) end return 0 end
local function f(n, k)
  local s, t, u = 0, 0.5, 3
  for i = 1, n do
    s = s + leaf(i, 1); t = t * 0.5 + i
    u = u ~ s; u = u + 1
    local w = s & 15
    s = s + X(k, i)
    s = s + leaf(w, i)
    t = t + w
    for j = 1, 2 do u = u + j; u = u * 3
      t = t - 0.5 end
  end
  return s, t, u
end
local function hk(ev, line) local i = debug.getinfo(2, "Sl") if i.short_src:find("tr_debug") then
  local s = {}
  for k = 1, 9 do local n, v = debug.getlocal(2, k) if not n or n:sub(1, 1) == "(" then break end s[#s + 1] = n .. "=" .. (type(v):sub(1,2) == "nu" and tostring(v) or type(v)) end
  P(ev, line, i.currentline, i.linedefined, table.concat(s, ",")) end end
act.line = function(i) if i == 13 then debug.sethook(hk, "l") elseif i == 15 then debug.sethook() end return 0 end
act.call = function(i) if i == 13 then debug.sethook(hk, "cr") elseif i == 15 then debug.sethook() end return 0 end
act.count = function(i) if i == 13 then debug.sethook(hk, "", 3) elseif i == 15 then debug.sethook() end return 0 end
act.count1 = function(i) if i == 13 then debug.sethook(hk, "l", 1) elseif i == 14 then debug.sethook() end return 0 end
act.all = function(i) if i == 3 then debug.sethook(hk, "crl", 2) elseif i == 4 then debug.sethook() end return 0 end
for v, val in pairs{[1] = 100, [2] = 2.25} do for loc = 1, 10 do if v == 2 and loc >= 6 and loc <= 8 then goto cont end
  act["set" .. loc .. "_" .. v] = function(i) if i == 9 then P("setlocal", debug.setlocal(2, loc, val)) end return 1 end ::cont:: end end
act.setstr = function(i) if i == 9 then P(debug.setlocal(2, 4, "12")) end return 1 end
act.err = function(i) if i == 9 then error("E") end return 1 end
act.getl = function(i) if i % 6 == 0 then local s = {} for k = 1, 20 do local n, v = debug.getlocal(2, k) if not n then break end s[#s+1] = n .. "=" .. (type(v) == "number" and tostring(v) or type(v)) end P(table.concat(s, " ")) end return 0 end
act.errhook = function(i) if i == 9 then debug.sethook(function(e, l) debug.sethook() error("H" .. l) end, "l") end return 0 end
act.setfloat = function(i) return i == 9 and 0.5 or 1 end
act.yes = function(i) return i == 9 and "3" or 1 end
act.nilv = function(i) if i ~= 9 then return 1 end end
local ks = {} for k in pairs(act) do ks[#ks+1] = k end table.sort(ks)
for r = 1, 70 do f(12, "none") end
for _, k in ipairs(ks) do P("==", k, xpcall(f, debug.traceback, 20, k)) debug.sethook() f(12, "none") end
-- the same with the hook set from a coroutine's outside
local co = coroutine.create(function(k) for i = 1, 5 do P(f(12, "yield")) end end)
act.yield = function(i) if i % 5 == 0 then coroutine.yield(i) end return 1 end
local ok = coroutine.resume(co) debug.sethook(co, hk, "l") coroutine.resume(co) debug.sethook(co)
P(debug.setlocal(co, 2, 2, 55), debug.setlocal(co, 2, 3, "7")) P(debug.traceback(co)) while coroutine.resume(co) and coroutine.status(co) ~= "dead" do end
print(table.concat(log, "\n"))
