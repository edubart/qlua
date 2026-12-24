-- objects with finalizers may hold files: in a small heap few of them may wait
-- for the collector, also when it lets other objects wait (LUAI_GENMINSIZE)
local open, most = 0, 0
local mt = {__gc = function () open = open - 1 end}
collectgarbage("generational")
for i = 1, 60000 do
  setmetatable({}, mt); open = open + 1
  if open > most then most = open end
end
print(most < 1000)
