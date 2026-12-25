--@ other small=60
-- A small build tool: reads an INI-like project description with variables, resolves the dependency
-- graph, "compiles" targets into digests, then edits some sources and rebuilds only what changed.
-- N is the number of targets in the project.
local n = tonumber(arg and arg[1]) or 4000

local fmt, concat, insert = string.format, table.concat, table.insert

local lcg = 31337
local function random(limit)
    lcg = lcg * 69621 % 2147483647
    return lcg % limit
end

local function digest(text, h)
    h = h or 5381
    for i = 1, #text, 4 do
        local a, b, c, d = text:byte(i, i + 3)
        h = (h * 33 + a + (b or 0) * 256 + (c or 0) * 65536 + (d or 0) * 16777216) % 4294967291
    end
    return h
end

----------------------------------------------------------------------------
-- generate the project: sources and their description

local sources = {}

local function makeSource(name, size)
    local lines = {}
    for i = 1, size do
        lines[i] = fmt("int %s_%d(int x) { return x * %d + %d; }", name, i, random(100), random(1000))
    end
    return concat(lines, "\n")
end

local function makeProject()
    local out = {
        "# generated project",
        "[vars]",
        "cc = qcc",
        "opt = -O2",
        "base = ${cc} ${opt}",
        "warn = -Wall -Wextra",
        "flags = ${base} ${warn}",
        "",
    }
    for i = 1, n do
        local name = "t" .. i
        local deps, seen = {}, {}
        if i > 1 then
            for _ = 1, random(4) do
                local d = "t" .. (i - 1 - random(math.min(i - 1, 40)))
                if not seen[d] then
                    seen[d] = true
                    deps[#deps + 1] = d
                end
            end
        end
        local files = {}
        for f = 1, 1 + random(3) do
            local file = fmt("src/%s_%d.c", name, f)
            sources[file] = makeSource(name .. "f" .. f, 2 + random(6))
            files[#files + 1] = file
        end
        insert(out, fmt("[target %s]", name))
        insert(out, "  srcs = " .. concat(files, " "))
        if #deps > 0 then insert(out, "  deps = " .. concat(deps, ", ")) end
        insert(out, i % 7 == 0 and "  cmd = ${flags} -g -c $in -o $out" or "  cmd = ${flags} -c $in -o $out")
        insert(out, "")
    end
    return concat(out, "\n")
end

----------------------------------------------------------------------------
-- parsing

local function expand(value, vars, depth)
    assert(depth < 10, "recursive variable")
    return (value:gsub("%${([%w_]+)}", function(key)
        local v = vars[key]
        if not v then error("unknown variable " .. key) end
        return expand(v, vars, depth + 1)
    end))
end

local function parse(text)
    local vars, targets, byName = {}, {}, {}
    local section, current
    for raw in (text .. "\n"):gmatch("([^\n]*)\n") do
        local line = raw:match("^%s*(.-)%s*$")
        if line == "" or line:sub(1, 1) == "#" then
            -- skip
        elseif line:match("^%[") then
            local kind, name = line:match("^%[(%a+)%s*([%w_]*)%]$")
            section = assert(kind, "bad section")
            if kind == "target" then
                current = { name = name, deps = {}, srcs = {}, users = {} }
                targets[#targets + 1] = current
                byName[name] = current
            end
        else
            local key, value = line:match("^([%w_]+)%s*=%s*(.*)$")
            assert(key, "bad line: " .. line)
            if section == "vars" then
                vars[key] = value
            elseif key == "srcs" then
                for file in value:gmatch("%S+") do insert(current.srcs, file) end
            elseif key == "deps" then
                for dep in value:gmatch("[^,%s]+") do insert(current.deps, dep) end
            else
                current[key] = value
            end
        end
    end
    for _, t in ipairs(targets) do
        t.cmd = expand(t.cmd, vars, 0)
        for _, d in ipairs(t.deps) do
            local dep = assert(byName[d], "no such target " .. d)
            insert(dep.users, t)
        end
    end
    return targets, byName
end

----------------------------------------------------------------------------
-- ordering

local function topological(targets)
    local waiting, ready, order = {}, {}, {}
    local level = {}
    for _, t in ipairs(targets) do
        waiting[t] = #t.deps
        level[t] = 1
        if #t.deps == 0 then ready[#ready + 1] = t end
    end
    local head = 1
    while ready[head] do
        local t = ready[head]
        head = head + 1
        order[#order + 1] = t
        for _, user in ipairs(t.users) do
            waiting[user] = waiting[user] - 1
            level[user] = math.max(level[user], level[t] + 1)
            if waiting[user] == 0 then ready[#ready + 1] = user end
        end
    end
    assert(#order == #targets, "dependency cycle")
    local deepest = 0
    for _, v in pairs(level) do
        if v > deepest then deepest = v end
    end
    return order, deepest
end

----------------------------------------------------------------------------
-- building

local function compile(command, file, text)
    local line = command:gsub("%$(%a+)", { ["in"] = file, out = (file:gsub("%.c$", ".o")) })
    local symbols, weight = 0, 0
    for name, mul, add in text:gmatch("int ([%w_]+)%(int x%) { return x %* (%d+) %+ (%d+); }") do
        symbols = symbols + 1
        weight = weight + tonumber(mul) * 3 + tonumber(add) + #name
    end
    return digest(line, digest(text)), symbols, weight
end

local cache = {}

local function build(order, byName)
    local stats = { built = 0, reused = 0, symbols = 0, weight = 0 }
    local outputs = {}
    for _, t in ipairs(order) do
        local key = { t.cmd }
        for _, file in ipairs(t.srcs) do key[#key + 1] = file .. ":" .. digest(sources[file]) end
        for _, dep in ipairs(t.deps) do key[#key + 1] = dep .. "@" .. outputs[byName[dep]] end
        local stamp = concat(key, ";")
        local entry = cache[t.name]
        if entry and entry.stamp == stamp then
            stats.reused = stats.reused + 1
        else
            local h = 0
            for _, file in ipairs(t.srcs) do
                local d, symbols, weight = compile(t.cmd, file, sources[file])
                h = (h * 31 + d) % 4294967291
                stats.symbols = stats.symbols + symbols
                stats.weight = stats.weight + weight
            end
            for _, dep in ipairs(t.deps) do h = digest(tostring(outputs[byName[dep]]), h) end
            entry = { stamp = stamp, output = fmt("%.0f", h) }
            cache[t.name] = entry
            stats.built = stats.built + 1
        end
        outputs[t] = entry.output
    end
    local total = 5381
    for _, t in ipairs(order) do total = digest(outputs[t], total) end
    return stats, total
end

local function report(label, stats, total)
    print(fmt("%-8s built %d reused %d symbols %d weight %d digest %.0f",
        label, stats.built, stats.reused, stats.symbols, stats.weight, total))
end

local description = makeProject()
local targets, byName = parse(description)
local order, depth = topological(targets)
print(fmt("targets %d depth %d description %d bytes", #targets, depth, #description))

local first, clean = build(order, byName)
report("full", first, clean)

local again, same = build(order, byName)
assert(again.built == 0 and same == clean, "rebuild of unchanged project did work")

for round = 1, 3 do
    for _ = 1, 1 + math.floor(n / 200) do
        local t = targets[1 + random(#targets)]
        local file = t.srcs[1 + random(#t.srcs)]
        sources[file] = sources[file] .. fmt("\nint patch%d_%d(int x) { return x * %d + 1; }", round, random(1000), round)
    end
    local stats, total = build(order, byName)
    report("edit " .. round, stats, total)
end
