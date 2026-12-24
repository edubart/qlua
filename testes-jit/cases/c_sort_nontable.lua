-- table.sort with an order function and what is no plain array: values with metamethods, keys in the hash part
local function less(a, b) return a < b end
local store = {5, 3, 9, 1, 7, 2}
debug.setmetatable(0, {__index = function(_, i) return store[i] end, __newindex = function(_, i, v) store[i] = v end,
  __len = function() return #store end})
table.sort(1, less); print(table.concat(store, " "))
debug.setmetatable(0, nil)
print(pcall(table.sort, 1, less))
local h = {[4] = 1}
for i = 3, 1, -1 do h[i] = i * 3 % 7 end
table.sort(h, function(a, b) return a > b end); print(table.concat(h, " "))
local log = {}
local p = setmetatable({}, {__index = function(_, i) return store[i] end, __newindex = function(_, i, v) log[#log + 1] = i; store[i] = v end,
  __len = function() return 5 end})
table.sort(p, function(a, b) return a > b end); print(table.concat(store, " "), table.concat(log, " "))
print(table.concat(p, ","), pcall(table.concat, p, ",", 1, 9))
