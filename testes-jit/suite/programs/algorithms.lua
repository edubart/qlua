-- Textbook algorithms, one function each, on data of different types.
local L = dofile "../_lib.lua"
local rnd = L.random(2024)

local function quicksort(t, lo, hi, less)
  while lo < hi do
    local p, i, j = t[(lo + hi) // 2], lo, hi
    while i <= j do
      while less(t[i], p) do i = i + 1 end
      while less(p, t[j]) do j = j - 1 end
      if i <= j then t[i], t[j] = t[j], t[i]; i, j = i + 1, j - 1 end
    end
    if j - lo < hi - i then quicksort(t, lo, j, less); lo = i else quicksort(t, i, hi, less); hi = j end
  end
end
local function mergesort(t)
  local n = #t
  if n <= 1 then return t end
  local a, b = {}, {}
  for i = 1, n do if i <= n // 2 then a[#a + 1] = t[i] else b[#b + 1] = t[i] end end
  a, b = mergesort(a), mergesort(b)
  local r, i, j = {}, 1, 1
  while a[i] ~= nil or b[j] ~= nil do
    if b[j] == nil or (a[i] ~= nil and a[i] <= b[j]) then r[#r + 1] = a[i]; i = i + 1 else r[#r + 1] = b[j]; j = j + 1 end
  end
  return r
end
local function heapsort(t)
  local n = #t
  local function down(i, n)
    local v = t[i]
    while true do
      local c = 2 * i
      if c > n then break end
      if c < n and t[c + 1] > t[c] then c = c + 1 end
      if t[c] <= v then break end
      t[i] = t[c]; i = c
    end
    t[i] = v
  end
  for i = n // 2, 1, -1 do down(i, n) end
  for i = n, 2, -1 do t[1], t[i] = t[i], t[1]; down(1, i - 1) end
  return t
end
local kinds = {int = function() return rnd(1000) - 500 end, float = function() return rnd(10000) / 16 end,
  mixed = function() local v = rnd(300); return v % 2 == 0 and v / 2 or v end, string = function() return "s" .. rnd(500) end}
for _, k in ipairs{"int", "float", "mixed", "string"} do
  local t = {} for i = 1, 400 do t[i] = kinds[k]() end
  local a, b, c = {table.unpack(t)}, mergesort(t), heapsort{table.unpack(t)}
  quicksort(a, 1, #a, function(x, y) return x < y end)
  local same = true
  for i = 1, #t do if a[i] ~= b[i] or b[i] ~= c[i] then same = false end end
  L.p(k, same, a[1], a[200], a[400])
end

local function levenshtein(a, b)
  local prev, cur = {}, {}
  for j = 0, #b do prev[j] = j end
  for i = 1, #a do
    cur[0] = i
    for j = 1, #b do
      local cost = a:byte(i) == b:byte(j) and 0 or 1
      cur[j] = math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost)
    end
    prev, cur = cur, prev
  end
  return prev[#b]
end
local function lcs(a, b)
  local m = {}
  for i = 0, #a do m[i] = {[0] = 0}; for j = 1, #b do m[i][j] = 0 end end
  for i = 1, #a do for j = 1, #b do
    if a:sub(i, i) == b:sub(j, j) then m[i][j] = m[i - 1][j - 1] + 1 else m[i][j] = math.max(m[i - 1][j], m[i][j - 1]) end
  end end
  local r, i, j = {}, #a, #b
  while i > 0 and j > 0 do
    if a:sub(i, i) == b:sub(j, j) then table.insert(r, 1, a:sub(i, i)); i, j = i - 1, j - 1
    elseif m[i - 1][j] >= m[i][j - 1] then i = i - 1 else j = j - 1 end
  end
  return table.concat(r)
end
print(levenshtein("kitten", "sitting"), levenshtein("", "abc"), levenshtein(("ab"):rep(30), ("ba"):rep(28)), lcs("AGGTABQXYZZY", "GXTXAYBXYZ"))

local function sieve(n)
  local s, r = {}, {}
  for i = 2, n do s[i] = true end
  for i = 2, math.floor(n ^ 0.5) do if s[i] then for j = i * i, n, i do s[j] = false end end end
  for i = 2, n do if s[i] then r[#r + 1] = i end end
  return r
end
local pr = sieve(5000); print(#pr, pr[#pr], pr[100])
local function factor(n) local f, d = {}, 2 while n > 1 do while n % d == 0 do f[#f + 1] = d; n = n // d end d = d + 1; if d * d > n and n > 1 then f[#f + 1] = n break end end return table.concat(f, "*") end
print(factor(720720), factor(600851475143), factor(97), factor(2 ^ 20 | 0))
local function powmod(b, e, m) local r = 1; b = b % m while e > 0 do if e & 1 == 1 then r = r * b % m end b = b * b % m; e = e >> 1 end return r end
local function isprime(n) if n < 2 then return false end for _, p in ipairs{2, 3, 5, 7, 11, 13} do if n % p == 0 then return n == p end end local d, s = n - 1, 0 while d % 2 == 0 do d = d // 2; s = s + 1 end
  for _, a in ipairs{2, 3, 5, 7} do local x = powmod(a, d, n) if x ~= 1 and x ~= n - 1 then local comp = true for _ = 1, s - 1 do x = x * x % n if x == n - 1 then comp = false break end end if comp then return false end end end return true end
local c = 0 for n = 1, 3000 do if isprime(n) then c = c + 1 end end print(c, isprime(1000003), isprime(1000001), powmod(3, 1000, 1000007))

-- graphs: Dijkstra with a binary heap, breadth first, topological order, union-find
local function dijkstra(g, src)
  local dist, heap, n, done = {[src] = 0}, {{0, src}}, 1, {}
  while n > 0 do
    local top = heap[1]; heap[1] = heap[n]; heap[n] = nil; n = n - 1
    local i = 1
    while true do local l = 2 * i; if l > n then break end if l < n and heap[l + 1][1] < heap[l][1] then l = l + 1 end if heap[i][1] <= heap[l][1] then break end heap[i], heap[l] = heap[l], heap[i]; i = l end
    local d, u = top[1], top[2]
    if not done[u] then
      done[u] = true
      for v, w in pairs(g[u]) do
        if not dist[v] or d + w < dist[v] then
          dist[v] = d + w; n = n + 1; heap[n] = {dist[v], v}; local k = n
          while k > 1 and heap[k][1] < heap[k // 2][1] do heap[k], heap[k // 2] = heap[k // 2], heap[k]; k = k // 2 end
        end
      end
    end
  end
  return dist
end
local g = {} for i = 1, 80 do g[i] = {} end
for i = 1, 80 do for _ = 1, 4 do local j = rnd(80); local w = rnd(20) / 2; g[i][j] = w; g[j][i] = w end end
local d = dijkstra(g, 1); local s = {} for i = 1, 80, 8 do s[#s + 1] = tostring(d[i]) end print(table.concat(s, " "))
local parent = {} for i = 1, 200 do parent[i] = i end
local function find(x) while parent[x] ~= x do parent[x] = parent[parent[x]]; x = parent[x] end return x end
local sets = 200 for _ = 1, 180 do local a, b = find(rnd(200)), find(rnd(200)) if a ~= b then parent[a] = b; sets = sets - 1 end end print("sets", sets)
local function topo(deps) local out, state = {}, {} local function visit(n) if state[n] == 1 then error("cycle at " .. n, 0) elseif not state[n] then state[n] = 1; for _, m in ipairs(deps[n] or {}) do visit(m) end state[n] = 2; out[#out + 1] = n end end for _, n in ipairs(deps) do visit(n) end return table.concat(out, " ") end
print(topo{"app", "lib", "core", "test", app = {"lib", "log"}, lib = {"core"}, test = {"app"}}, pcall(topo, {"a", a = {"b"}, b = {"c"}, c = {"a"}}))

-- backtracking: queens, sudoku, knapsack, subsets, permutations
local function queens(n) local cols, d1, d2, count = {}, {}, {}, 0 local function place(r) if r > n then count = count + 1 return end for c = 1, n do if not (cols[c] or d1[r + c] or d2[r - c + n]) then cols[c], d1[r + c], d2[r - c + n] = true, true, true; place(r + 1); cols[c], d1[r + c], d2[r - c + n] = nil, nil, nil end end end place(1) return count end
print(queens(6), queens(7))
local function sudoku(str)
  local b, steps = {}, 0
  for i = 1, 81 do b[i] = tonumber(str:sub(i, i)) or 0 end
  local function ok(p, v) local r, c = (p - 1) // 9, (p - 1) % 9 for k = 0, 8 do if b[r * 9 + k + 1] == v or b[k * 9 + c + 1] == v or b[(r // 3 * 3 + k // 3) * 9 + c // 3 * 3 + k % 3 + 1] == v then return false end end return true end
  local function solve(p) while p <= 81 and b[p] ~= 0 do p = p + 1 end if p > 81 then return true end for v = 1, 9 do if ok(p, v) then steps = steps + 1; b[p] = v; if solve(p + 1) then return true end b[p] = 0 end end return false end
  return solve(1) and table.concat(b), steps
end
print(sudoku "530070000600195000098000060800060003400803001700020006060000280000419005000080079")
local function knapsack(items, cap) local best = {} for w = 0, cap do best[w] = 0 end for _, it in ipairs(items) do for w = cap, it.w, -1 do local v = best[w - it.w] + it.v if v > best[w] then best[w] = v end end end return best[cap] end
print(knapsack({{w = 12, v = 4}, {w = 2, v = 2.5}, {w = 1, v = 1}, {w = 4, v = 10}, {w = 1, v = 2}}, 15))
local function perms(t, n, f) if n == 0 then f(t) return end for i = 1, n do t[i], t[n] = t[n], t[i]; perms(t, n - 1, f); t[i], t[n] = t[n], t[i] end end
local h = 0 perms({1, 2, 3, 4, 5, 6}, 6, function(t) h = (h * 7 + t[1] * t[6] + t[3]) % 1000003 end) print(h)
-- numbers: matrix product and determinant, Newton, Simpson, fixed point, base conversion, roman numerals
local function matmul(a, b) local r = {} for i = 1, #a do local ri = {} for j = 1, #b[1] do local s = 0 for k = 1, #b do s = s + a[i][k] * b[k][j] end ri[j] = s end r[i] = ri end return r end
local function det(m) local n, d = #m, 1.0 for i = 1, n do local p = i for r = i + 1, n do if math.abs(m[r][i]) > math.abs(m[p][i]) then p = r end end if m[p][i] == 0 then return 0 end if p ~= i then m[p], m[i] = m[i], m[p]; d = -d end d = d * m[i][i] for r = i + 1, n do local f = m[r][i] / m[i][i] for c = i, n do m[r][c] = m[r][c] - f * m[i][c] end end end return d end
local a, b = {}, {} for i = 1, 12 do a[i], b[i] = {}, {} for j = 1, 12 do a[i][j] = rnd(9) - 5; b[i][j] = rnd(16) / 4 end end
local ab = matmul(a, b); L.p(ab[1][1], ab[12][12], ab[5][7], ("%.6g"):format(det(ab)), ("%.6g"):format(det{{2, 0, 1}, {1, 3, 2}, {1, 1, 1}}))
local function newton(f, x) for i = 1, 50 do local fx = f(x); local dx = (f(x + 1e-6) - fx) / 1e-6; local nx = x - fx / dx; if math.abs(nx - x) < 1e-12 then return nx, i end x = nx end return x end
print(("%.9f %.9f"):format((newton(function(x) return x * x - 2 end, 1)), (newton(function(x) return math.cos(x) - x end, 1.0))))
local function simpson(f, a, b, n) local h, s = (b - a) / n, f(a) + f(b) for i = 1, n - 1 do s = s + f(a + i * h) * (i % 2 == 0 and 2 or 4) end return s * h / 3 end
print(("%.10f %.10f"):format(simpson(math.sin, 0, math.pi, 200), simpson(function(x) return x ^ 3 - x end, 0, 2, 50)))
local function tobase(n, b) if n == 0 then return "0" end local s, neg = "", n < 0 if neg then n = -n end while n > 0 do local d = n % b; s = ("0123456789abcdefghijklmnopqrstuvwxyz"):sub(d + 1, d + 1) .. s; n = n // b end return neg and "-" .. s or s end
local bad = 0 for i = -500, 500, 7 do for b = 2, 36, 3 do if tonumber(tobase(i, b), b) ~= i then bad = bad + 1 end end end print(bad, tobase(255, 2), tobase(-255, 16), tobase(math.maxinteger, 36))
local function roman(n) local r = {} for _, p in ipairs{{1000, "M"}, {900, "CM"}, {500, "D"}, {400, "CD"}, {100, "C"}, {90, "XC"}, {50, "L"}, {40, "XL"}, {10, "X"}, {9, "IX"}, {5, "V"}, {4, "IV"}, {1, "I"}} do while n >= p[1] do r[#r + 1] = p[2]; n = n - p[1] end end return table.concat(r) end
local function unroman(s) local v, t, last = {I = 1, V = 5, X = 10, L = 50, C = 100, D = 500, M = 1000}, 0, 0 for ch in s:reverse():gmatch "." do local x = v[ch] if x < last then t = t - x else t = t + x; last = x end end return t end
for i = 1, 2100 do if unroman(roman(i)) ~= i then print("roman", i) end end print(roman(1994), roman(2026))
local function bsearch(t, x) local lo, hi = 1, #t while lo <= hi do local m = (lo + hi) // 2; local v = t[m] if v == x then return m elseif v < x then lo = m + 1 else hi = m - 1 end end return nil, lo end
local hits = 0 for x = 1, 5000 do if bsearch(pr, x) then hits = hits + 1 end end print(hits, bsearch(pr, 4), bsearch(pr, 1e9), bsearch({}, 1), bsearch({"a", "c", "e"}, "c"))
