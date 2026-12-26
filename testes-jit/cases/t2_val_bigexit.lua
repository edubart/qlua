-- The value compiler: exits with more than 256 slots for values and objects
local function f (n, k)
local v0 = 0.5
local v1 = 1.5
local v2 = 2.5
local v3 = 3.5
local v4 = 4.5
local v5 = 5.5
local v6 = 6.5
local v7 = 7.5
local v8 = 8.5
local v9 = 9.5
local v10 = 10.5
local v11 = 11.5
local v12 = 12.5
local v13 = 13.5
local v14 = 14.5
local v15 = 15.5
local v16 = 16.5
local v17 = 17.5
local v18 = 18.5
local v19 = 19.5
local o0 = {a = 0.25, b = 1.25, c = 2.25, d = 3.25, e = 4.25, f = 5.25, g = 6.25, h = 7.25}
local o1 = {a = 10.25, b = 11.25, c = 12.25, d = 13.25, e = 14.25, f = 15.25, g = 16.25, h = 17.25}
local o2 = {a = 20.25, b = 21.25, c = 22.25, d = 23.25, e = 24.25, f = 25.25, g = 26.25, h = 27.25}
local o3 = {a = 30.25, b = 31.25, c = 32.25, d = 33.25, e = 34.25, f = 35.25, g = 36.25, h = 37.25}
local o4 = {a = 40.25, b = 41.25, c = 42.25, d = 43.25, e = 44.25, f = 45.25, g = 46.25, h = 47.25}
local o5 = {a = 50.25, b = 51.25, c = 52.25, d = 53.25, e = 54.25, f = 55.25, g = 56.25, h = 57.25}
local o6 = {a = 60.25, b = 61.25, c = 62.25, d = 63.25, e = 64.25, f = 65.25, g = 66.25, h = 67.25}
local o7 = {a = 70.25, b = 71.25, c = 72.25, d = 73.25, e = 74.25, f = 75.25, g = 76.25, h = 77.25}
for i = 1, n do
v0 = v0 * 0.5 + v1
v1 = v1 * 0.5 + v2
v2 = v2 * 0.5 + v3
v3 = v3 * 0.5 + v4
v4 = v4 * 0.5 + v5
v5 = v5 * 0.5 + v6
v6 = v6 * 0.5 + v7
v7 = v7 * 0.5 + v8
v8 = v8 * 0.5 + v9
v9 = v9 * 0.5 + v10
v10 = v10 * 0.5 + v11
v11 = v11 * 0.5 + v12
v12 = v12 * 0.5 + v13
v13 = v13 * 0.5 + v14
v14 = v14 * 0.5 + v15
v15 = v15 * 0.5 + v16
v16 = v16 * 0.5 + v17
v17 = v17 * 0.5 + v18
v18 = v18 * 0.5 + v19
v19 = v19 * 0.5 + v0
o0.a = o0.a + v0
o0.b = o0.b + v1
o0.c = o0.c + v2
o0.d = o0.d + v3
o0.e = o0.e + v4
o0.f = o0.f + v5
o1.a = o1.a + v8
o1.b = o1.b + v9
o1.c = o1.c + v10
o1.d = o1.d + v11
o1.e = o1.e + v12
o1.f = o1.f + v13
o2.a = o2.a + v16
o2.b = o2.b + v17
o2.c = o2.c + v18
o2.d = o2.d + v19
o2.e = o2.e + v0
o2.f = o2.f + v1
o3.a = o3.a + v4
o3.b = o3.b + v5
o3.c = o3.c + v6
o3.d = o3.d + v7
o3.e = o3.e + v8
o3.f = o3.f + v9
o4.a = o4.a + v12
o4.b = o4.b + v13
o4.c = o4.c + v14
o4.d = o4.d + v15
o4.e = o4.e + v16
o4.f = o4.f + v17
o5.a = o5.a + v0
o5.b = o5.b + v1
o5.c = o5.c + v2
o5.d = o5.d + v3
o5.e = o5.e + v4
o5.f = o5.f + v5
o6.a = o6.a + v8
o6.b = o6.b + v9
o6.c = o6.c + v10
o6.d = o6.d + v11
o6.e = o6.e + v12
o6.f = o6.f + v13
o7.a = o7.a + v16
o7.b = o7.b + v17
o7.c = o7.c + v18
o7.d = o7.d + v19
o7.e = o7.e + v0
o7.f = o7.f + v1
if i == k then break end
end
return {v0, v1, v2, v3, v4, v5, v6, v7, v8, v9, v10, v11, v12, v13, v14, v15, v16, v17, v18, v19}, {o0, o1, o2, o3, o4, o5, o6, o7} end
local function sh (v, o) local s = {}
 for i = 1, #v do s[#s + 1] = tostring(v[i]) end
 for i = 1, #o do for c in ("abcdefgh"):gmatch"." do s[#s + 1] = tostring(o[i][c]) end end
 print(table.concat(s, " ")) end
for t = 1, 150 do sh(f(20, t % 25)) end
