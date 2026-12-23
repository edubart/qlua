-- tier 2: float fields checked and loaded at once, while type, key, node and
-- metatable change
local function show(...) local t = table.pack(...) for i = 1, t.n do t[i] = (math.type(t[i]) or type(t[i])) .. ":" .. tostring(t[i]) end print(table.concat(t, " ")) end
local seen
local function run(p, q, n, act)
  local s, a, b = 0.0, 0, 1
  for i = 1, n do
    local x = p.x; seen = x
    s = s + (x or 0)
    if i % 13 == 7 then act(p, q, i) end
    s = s + (q.y or 1) * (p.x or 2) + (q.x or 3)
    p.x = i % 29 == 0 and i or (i + 0.25)
    a = a + b; b = b ~ i
    local z = p.x; if z then s = s + z end
  end
  return s, a, b, seen
end
local function mk() return {x = 1.5, y = 2.5}, {x = 3.5, y = 4.5} end
local acts = {
  none = function() end,
  int = function(p, q, i) q.y = i end,
  str = function(p, q, i) q.y = i % 2 == 0 and "10" or "0x10p1" end,
  gone = function(p, q, i) q.y = nil end,
  gonegc = function(p, q, i) p.x = nil; q.y = nil; collectgarbage() end,
  grow = function(p, q, i) for k = 1, 9 do q["k" .. i .. k] = k end end,
  growp = function(p, q, i) p["w" .. i] = i; q["w" .. i] = 0.5 end,
  shrink = function(p, q, i) for k in pairs(q) do if k ~= "y" and k ~= "x" then q[k] = nil end end; q["z" .. i] = 1.0; q[i] = 2.0; q[i + 1000] = 1 end,
  meta = function(p, q, i) q.y = nil; setmetatable(q, {__index = function(t, k) return i + 0.5 end}) end,
  meta2 = function(p, q, i) p.x = nil; setmetatable(p, {__index = {x = i % 2 == 0 and i or i + 0.5}, __newindex = function(t, k, v) rawset(t, k, v * 2) end}) end,
  tab = function(p, q, i) if i > 40 then q.y = {} end end,
  swap = function(p, q, i) p.x, p.y, q.x, q.y = q.y, q.x, p.y, p.x end,
}
local names = {} for k in pairs(acts) do names[#names + 1] = k end table.sort(names)
for r = 1, 3 do for _, k in ipairs(names) do local p, q = mk() show(k, pcall(run, p, q, 200, acts[k])) end end
-- table and key slots reused by the load itself; same table twice; chains
local function chain(o, n) local s = 0.0 for i = 1, n do local o = o.n; o = o.x; s = s + o; if i % 50 == 0 then show(i, o, s) end end return s end
local o = {n = {x = 1.25}}; o.n.n = o
for i = 1, 5 do show(chain(o, 200)); o.n.x = o.n.x + 0.5 end
o.n.x = 7; show(chain(o, 200)); o.n = {y = 1, x = 2.5}; show(chain(o, 100)); o.n = setmetatable({}, {__index = {x = 0.75}}); show(chain(o, 100))
show(pcall(chain, {n = 5}, 10)); show(pcall(chain, {n = {}}, 10))
