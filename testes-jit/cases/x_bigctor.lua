-- added: large table constructors (SETLIST batches, EXTRAARG, big hash part)
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local parts = {}
for i = 1, 1000 do parts[i] = tostring(i) end
local hs = {}
for i = 1, 300 do hs[i] = "k" .. i .. "=" .. i end
local big = assert(load("local x = ... return {" .. table.concat(parts, ",") .. ", x, " .. table.concat(hs, ",") .. "}"))
case("ctor.big", function(i) local t = big(i); local n = 0; for _ in pairs(t) do n = n + 1 end
  return #t, t[1000], t[1001], t.k300, n end)
local mixed = assert(load("local f = ... return {f(), " .. table.concat(parts, ",", 1, 70) .. ", f()}"))
case("ctor.mixed_multret", function() local t = mixed(function() return "a", "b" end); return #t, t[1], t[71], t[72] end)
