-- Text programs: CSV, INI, JSON, templates, word counts, wrapping, diff,
-- compression (LZW, Huffman, LZ77, run length), date arithmetic, formatting.
local L = dofile "../_lib.lua"

local function parsecsv(s)
  local rows, row, i = {}, {}, 1
  while i <= #s do
    local field
    if s:sub(i, i) == '"' then
      local parts, j = {}, i + 1
      while true do
        local q = s:find('"', j, true) or error("unclosed quote in row " .. #rows + 1, 0)
        parts[#parts + 1] = s:sub(j, q - 1)
        if s:sub(q + 1, q + 1) == '"' then parts[#parts + 1] = '"'; j = q + 2 else i = q + 1; break end
      end
      field = table.concat(parts)
    else field, i = s:match("^([^,\n]*)()", i) end
    row[#row + 1] = field
    local c = s:sub(i, i); i = i + 1
    if c ~= "," then rows[#rows + 1] = row; row = {} elseif i > #s then row[#row + 1] = "" end
  end
  return rows
end
local function tocsv(rows) local r = {} for i, row in ipairs(rows) do local f = {} for j, v in ipairs(row) do f[j] = v:find '[,"\n]' and '"' .. v:gsub('"', '""') .. '"' or v end r[i] = table.concat(f, ",") end return table.concat(r, "\n") .. "\n" end
local csv = 'id,name,note\n1,"Smith, J.","said ""hi"""\n2,Ann,\n3,"two\nlines",x\n'
for i = 4, 80 do csv = csv .. i .. ",n" .. i % 7 .. "," .. i * 1.5 .. "\n" end
local rows = parsecsv(csv); print(#rows, #rows[1], rows[2][2], rows[2][3], #rows[3], rows[4][2], tocsv(rows) == csv, pcall(parsecsv, 'a,"b'))
local by = {} for i = 5, #rows do local r = rows[i]; by[r[2]] = (by[r[2]] or 0) + tonumber(r[3]) end local ks = {} for k, v in pairs(by) do ks[#ks + 1] = k .. "=" .. v end table.sort(ks); print(table.concat(ks, " "))

local function ini(s) local t, sec = {}, nil; sec = t local n = 0 for l in (s .. "\n"):gmatch "(.-)\r?\n" do n = n + 1; local line = l:gsub("%s*[;#].*$", "") local name = line:match "^%s*%[([%w.]+)%]%s*$" if name then sec = t for part in name:gmatch "[^.]+" do sec[part] = sec[part] or {}; sec = sec[part] end elseif line:find "%S" then local k, v = line:match "^%s*([%w_]+)%s*=%s*(.-)%s*$" if not k then return nil, "line " .. n .. ": " .. line end if v == "true" or v == "false" then v = v == "true" elseif tonumber(v) then v = tonumber(v) elseif v:find "," then local l = {} for e in v:gmatch "[^,%s]+" do l[#l + 1] = e end v = l end sec[k] = v end end return t end
local cfg = ini "debug = true ; yes\n[server]\nport=8080\nhost = example.org\r\n[server.tls]\nciphers = a, b,c # list\nlevel=1.5\n[x]\n"; print(cfg.debug, cfg.server.port, cfg.server.host, cfg.server.tls.ciphers[3], cfg.server.tls.level, next(cfg.x)); print(ini "a=1\n???")

-- JSON written the usual way, with an encoder that sorts keys
local null = setmetatable({}, {__tostring = function() return "null" end})
local function decode(s)
  local i = 1
  local function fail(m) error(("%s at %d"):format(m, i), 0) end
  local function ws() i = s:find("%S", i) or #s + 1 end
  local value
  local esc = {b = "\b", f = "\f", n = "\n", r = "\r", t = "\t", ['"'] = '"', ["\\"] = "\\", ["/"] = "/"}
  local function str() local b = {} i = i + 1 while true do local j = s:find('["\\]', i) or fail "unclosed string" b[#b + 1] = s:sub(i, j - 1) if s:byte(j) == 34 then i = j + 1; return table.concat(b) end local e = s:sub(j + 1, j + 1) if e == "u" then b[#b + 1] = utf8.char(tonumber(s:sub(j + 2, j + 5), 16) or fail "bad escape"); i = j + 6 else b[#b + 1] = esc[e] or fail "bad escape"; i = j + 2 end end end
  function value() ws() local c = s:sub(i, i) if c == "{" then local t = {} i = i + 1; ws() if s:sub(i, i) == "}" then i = i + 1 return t end while true do ws() if s:sub(i, i) ~= '"' then fail "key expected" end local k = str(); ws() if s:sub(i, i) ~= ":" then fail "':' expected" end i = i + 1; t[k] = value(); ws() local d = s:sub(i, i); i = i + 1 if d == "}" then return t elseif d ~= "," then i = i - 1; fail "',' expected" end end elseif c == "[" then local t, n = {}, 0 i = i + 1; ws() if s:sub(i, i) == "]" then i = i + 1 return t end while true do n = n + 1; t[n] = value(); ws() local d = s:sub(i, i); i = i + 1 if d == "]" then return t elseif d ~= "," then i = i - 1; fail "',' expected" end end elseif c == '"' then return str() end
    local w = s:match("^%a+", i) if w then i = i + #w if w == "true" then return true elseif w == "false" then return false elseif w == "null" then return null end fail("unknown word " .. w) end local n = s:match("^-?%d+%.?%d*[eE]?[-+]?%d*", i) if not n then fail "value expected" end i = i + #n return tonumber(n) end
  local v = value(); ws() if i <= #s then fail "trailing text" end return v
end
local function encode(v) local t = type(v) if v == null then return "null" elseif t == "table" then local r = {} if #v > 0 or next(v) == nil then for i, e in ipairs(v) do r[i] = encode(e) end return "[" .. table.concat(r, ",") .. "]" end for k in pairs(v) do r[#r + 1] = k end table.sort(r) for i, k in ipairs(r) do r[i] = ("%q:"):format(k) .. encode(v[k]) end return "{" .. table.concat(r, ",") .. "}" elseif t == "string" then return '"' .. v:gsub('[%c"\\]', function(c) return ("\\u%04x"):format(c:byte()) end) .. '"' end return tostring(v) end
local doc = '{"a": [1, 2.5, -3e2, true, null], "b": {"c": "x\\ty\\u00e9\\"", "d": []}, "n": 12345678901}'
local one = encode(decode(doc)); print(one, encode(decode(one)) == one) local many = "[" .. (doc .. ","):rep(60) .. doc .. "]" print(#encode(decode(many)), #decode(many)) for _, bad in ipairs{"", "[1,", '{"a" 1}', '{a:1}', "[1 2]", '"abc', "nul", "[1] x", '"\\x"'} do print(bad, pcall(decode, bad)) end

-- words: frequencies, wrapping, justification, title case, caesar, palindromes, anagrams
local text = ("It was the best of times, it was the worst of times, it was the age of wisdom, it was the age of foolishness, it was the epoch of belief, it was the epoch of incredulity; "):rep(4)
local freq, list = {}, {} for w in text:lower():gmatch "%a+" do if not freq[w] then list[#list + 1] = w end freq[w] = (freq[w] or 0) + 1 end table.sort(list, function(a, b) if freq[a] ~= freq[b] then return freq[a] > freq[b] end return a < b end) for i = 1, 5 do io.write(list[i], " ", freq[list[i]], i < 5 and ", " or "\n") end
local function wrap(s, w) local lines, line = {}, "" for word in s:gmatch "%S+" do if #line + #word + 1 > w and line ~= "" then lines[#lines + 1] = line; line = word else line = line == "" and word or line .. " " .. word end end lines[#lines + 1] = line return lines end
local function justify(l, w) local gaps = select(2, l:gsub(" ", "")) if gaps == 0 then return l end local extra, k = w - #l, 0 return (l:gsub(" ", function() k = k + 1 return (" "):rep(1 + extra // gaps + (k <= extra % gaps and 1 or 0)) end)) end
for i, l in ipairs(wrap(text, 38)) do if i <= 6 then print("|" .. justify(l, 38) .. "|") end end
local function caesar(s, k) return (s:gsub("%a", function(c) local b = c:byte() < 97 and 65 or 97 return string.char((c:byte() - b + k) % 26 + b) end)) end print(caesar("Hello, World", 3), caesar(caesar(text, 11), -11) == text, (("the title of it"):gsub("(%a)(%w*)", function(a, b) return a:upper() .. b end)))
local groups = {} for w in ("listen silent enlist google elgoog abc cab"):gmatch "%a+" do local c = {} for ch in w:gmatch "." do c[#c + 1] = ch end table.sort(c); local k = table.concat(c); groups[k] = (groups[k] and groups[k] .. "," or "") .. w end local gs = {} for _, v in pairs(groups) do gs[#gs + 1] = v end table.sort(gs); print(table.concat(gs, " ")) local function ispal(s) s = s:lower():gsub("%A", "") return s == s:reverse() end print(ispal "A man, a plan, a canal: Panama", ispal "no")

-- a template engine that makes functions; string interpolation; a line diff
local function template(s) local code = {"local _o, _e = {}, ..."} local i = 1 while true do local a, b, kind, body = s:find("<%%(=?)(.-)%%>", i) if not a then break end code[#code + 1] = ("_o[#_o+1] = %q"):format(s:sub(i, a - 1)); code[#code + 1] = kind == "=" and "_o[#_o+1] = tostring(" .. body .. ")" or body; i = b + 1 end code[#code + 1] = ("_o[#_o+1] = %q return table.concat(_o)"):format(s:sub(i)) local src = table.concat(code, "\n") return function(env) return assert(load(src, "=tpl", "t", setmetatable(env, {__index = _G})))() end end
local page = template "<ul><% for i, x in ipairs(items) do %>\n<li n=<%= i %>><%= x:upper() %></li><% end %>\n</ul><%= #items > 2 and 'many' or 'few' %>" print(page{items = {"a", "b", "c"}}) for i = 1, 20 do assert(#page{items = {i .. "", "x"}} > 40) end print(pcall(template "<% if %>", {})) print(("${name} is ${age}, ${missing}"):gsub("%${(%w+)}", {name = "Ann", age = 30}))
local function diff(a, b) local n, m, c = #a, #b, {} for i = 0, n do c[i] = {} for j = 0, m do c[i][j] = 0 end end for i = n - 1, 0, -1 do for j = m - 1, 0, -1 do c[i][j] = a[i + 1] == b[j + 1] and c[i + 1][j + 1] + 1 or math.max(c[i + 1][j], c[i][j + 1]) end end local i, j, out = 0, 0, {} while i < n or j < m do if i < n and j < m and a[i + 1] == b[j + 1] then out[#out + 1] = " " .. a[i + 1]; i, j = i + 1, j + 1 elseif j < m and (i == n or c[i][j + 1] > c[i + 1][j]) then out[#out + 1] = "+" .. b[j + 1]; j = j + 1 else out[#out + 1] = "-" .. a[i + 1]; i = i + 1 end end return table.concat(out, "|") end
local function split(s, sep) local r = {} for p in (s .. sep):gmatch("(.-)" .. sep:gsub("%p", "%%%0")) do r[#r + 1] = p end return r end print(diff(split("a.b.c.d.e.f", "."), split("a.x.c.e.f.g", ".")), #split("", ","), table.concat(split("a,,b", ","), "/"))

-- compression
local function lzw(s) local d, n, w, out = {}, 256, "", {} for i = 0, 255 do d[string.char(i)] = i end for c in s:gmatch "." do if d[w .. c] then w = w .. c else out[#out + 1] = d[w]; d[w .. c] = n; n = n + 1; w = c end end if w ~= "" then out[#out + 1] = d[w] end return out end local function unlzw(t) local d, n = {}, 256 for i = 0, 255 do d[i] = string.char(i) end local w = d[t[1]]; local out = {w} for i = 2, #t do local e = d[t[i]] or w .. w:sub(1, 1); out[#out + 1] = e; d[n] = w .. e:sub(1, 1); n = n + 1; w = e end return table.concat(out) end local z = lzw(text) print("lzw", #text, #z, unlzw(z) == text, unlzw(lzw(("a"):rep(50))) == ("a"):rep(50))
local function huffman(s) local f, q = {}, {} for c in s:gmatch "." do f[c] = (f[c] or 0) + 1 end for c, n in pairs(f) do q[#q + 1] = {n = n, c = c, min = c} end local function less(a, b) return a.n > b.n or a.n == b.n and a.min > b.min end while #q > 1 do table.sort(q, less) local a, b = table.remove(q), table.remove(q); q[#q + 1] = {n = a.n + b.n, a, b, min = a.min < b.min and a.min or b.min} end local codes = {} local function walk(n, p) if n.c then codes[n.c] = p == "" and "0" or p else walk(n[1], p .. "0"); walk(n[2], p .. "1") end end walk(q[1], "") local bits = s:gsub(".", codes) local out, n = {}, q[1] for b in bits:gmatch "." do n = n[b == "0" and 1 or 2]; if n.c then out[#out + 1] = n.c; n = q[1] end end return #bits, table.concat(out) == s, codes.e end print("huffman", huffman(text))
local function lz77(s) local i, out = 1, {} while i <= #s do local best, dist = 0, 0 for j = math.max(1, i - 200), i - 1 do local k = 0 while k < 15 and s:byte(j + k) == s:byte(i + k) and i + k <= #s do k = k + 1 end if k > best then best, dist = k, i - j end end if best > 2 then out[#out + 1] = {dist, best}; i = i + best else out[#out + 1] = s:sub(i, i); i = i + 1 end end return out end local function unlz77(t) local s = "" for _, e in ipairs(t) do if type(e) == "string" then s = s .. e else for _ = 1, e[2] do s = s .. s:sub(-e[1], -e[1]) end end end return s end local y = lz77(text:sub(1, 350)) print("lz77", #y, unlz77(y) == text:sub(1, 350))
local function rle(s) return (s:gsub("(.)%1*", function(c) return c end)) end local function rle2(s) local r, i = {}, 1 while i <= #s do local c = s:sub(i, i); local j = s:match("^" .. c .. "+()", i); r[#r + 1] = (j - i) .. c; i = j end return table.concat(r) end local function unrle(s) return (s:gsub("(%d+)(%D)", function(n, c) return c:rep(n) end)) end print(rle "aaabccd", rle2 "aaabccd", unrle(rle2(("x"):rep(12) .. "yz")) == ("x"):rep(12) .. "yz")

-- dates by arithmetic, number formats, durations, tables of text, hexdump
local function days(y, m, d) if m <= 2 then y = y - 1 end local era = y // 400; local yoe = y - era * 400; local doy = (153 * (m + (m > 2 and -3 or 9)) + 2) // 5 + d - 1; return era * 146097 + yoe * 365 + yoe // 4 - yoe // 100 + doy - 719468 end local function civil(z) z = z + 719468; local era = z // 146097; local doe = z - era * 146097; local yoe = (doe - doe // 1460 + doe // 36524 - doe // 146096) // 365; local doy = doe - (365 * yoe + yoe // 4 - yoe // 100); local mp = (5 * doy + 2) // 153; local m = mp + (mp < 10 and 3 or -9); return yoe + era * 400 + (m <= 2 and 1 or 0), m, doy - (153 * mp + 2) // 5 + 1 end
local bad = 0 for z = -800000, 800000, 1237 do if days(civil(z)) ~= z then bad = bad + 1 end end print(bad, days(1970, 1, 1), days(2024, 2, 29), (days(2026, 12, 25) + 4) % 7, civil(20000)) local function cal(y, m) local first, n = (days(y, m, 1) + 3) % 7, days(m == 12 and y + 1 or y, m % 12 + 1, 1) - days(y, m, 1) local s = ("   "):rep(first) for d = 1, n do s = s .. ("%2d "):format(d) if (first + d) % 7 == 0 then s = s .. "\n" end end return s end print(cal(2024, 2))
local function commas(n) local s = ("%.2f"):format(n) local int, frac = s:match "^(-?%d+)(%.%d+)$" int = int:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^(-?),", "%1") return int .. frac end print(commas(1234567.891), commas(-999), commas(-123456), commas(0)) local function dur(s) local r = {} for _, u in ipairs{{86400, "d"}, {3600, "h"}, {60, "m"}, {1, "s"}} do local n = s // u[1] if n > 0 then r[#r + 1] = ("%d%s"):format(n, u[2]) end s = s % u[1] end return table.concat(r, " ") end print(dur(93784), dur(59), dur(3600.0), dur(0))
local function tab(rows) local w = {} for _, r in ipairs(rows) do for i, c in ipairs(r) do w[i] = math.max(w[i] or 0, #tostring(c)) end end local out = {} for _, r in ipairs(rows) do local l = {} for i, c in ipairs(r) do l[i] = type(c) == "number" and ("%" .. w[i] .. "s"):format(c) or ("%-" .. w[i] .. "s"):format(c) end out[#out + 1] = table.concat(l, " | ") end return table.concat(out, "\n") end print(tab{{"name", "n", "x"}, {"apple", 5, 2.25}, {"fig", 1200, "none"}}) local function hexdump(s) for i = 1, #s, 16 do local c = s:sub(i, i + 15) print(("%04x  %-47s  %s"):format(i - 1, c:gsub(".", function(b) return ("%02x "):format(b:byte()) end):sub(1, -2), (c:gsub("[^%g ]", ".")))) end end hexdump "Hello,\0\1\2 world!\nThe end\255"
