-- the first major collection after minor ones waits in heaps of 1 MB or more,
-- with the default pause ('setpause'): the heap must stay bounded all the same
collectgarbage("generational")
for _, pause in ipairs {250, 200} do
  collectgarbage("param", "pause", pause)
  for _, n in ipairs {500, 12000, 40000} do   -- about 0.1, 1.4 and 5 MB
    collectgarbage()
    local first, head, tail, most = collectgarbage("count"), 1, 0, 0
    local queue = {}
    for i = 1, 20 * n do   -- all objects get old, then die
      tail = tail + 1; queue[tail] = {i}
      if tail - head >= n then queue[head] = nil; head = head + 1 end
      if i % 64 == 0 then most = math.max(most, collectgarbage("count")) end
    end
    local used = (most - first) * 1024 / n
    print(pause, n, used < 700 + 4 * 2^20 / n, queue[tail][1])
  end
end
