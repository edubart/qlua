-- Markdown to HTML converter for the common subset: headings, paragraphs,
-- nested lists, block quotes, fenced code, rules and inline markup.

local function escape(s)
  return (s:gsub("[&<>\"]", { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;", ['"'] = "&quot;" }))
end

local function slug(title)
  return (title:lower():gsub("[^%w%s-]", ""):gsub("%s+", "-"))
end

-- Code spans are taken out first so that their content is left alone
local function inline(text)
  local spans = {}
  text = text:gsub("`([^`]+)`", function(code)
    spans[#spans + 1] = "<code>" .. escape(code) .. "</code>"
    return "\1" .. #spans .. "\2"
  end)
  text = escape(text)
  text = text:gsub("!%[([^%]]*)%]%(([^%)]+)%)", '<img src="%2" alt="%1">')
  text = text:gsub("%[([^%]]+)%]%(([^%)]+)%)", function(label, url)
    local external = url:match("^https?://") and ' rel="external"' or ""
    return '<a href="' .. url .. '"' .. external .. ">" .. label .. "</a>"
  end)
  text = text:gsub("%*%*(.-)%*%*", "<strong>%1</strong>")
  text = text:gsub("%*([^%*]+)%*", "<em>%1</em>")
  text = text:gsub("%f[%w_]_([^_]+)_%f[^%w_]", "<em>%1</em>")
  return (text:gsub("\1(%d+)\2", function(i) return spans[tonumber(i)] end))
end

local convert

local function listItem(line)
  local indent, bullet, text = line:match("^(%s*)([%-%*%+])%s+(.*)$")
  if indent then return #indent, "ul", text end
  indent, bullet, text = line:match("^(%s*)(%d+)%.%s+(.*)$")
  if indent then return #indent, "ol", text end
end

local function parseList(lines, i, out)
  local depth, tag = listItem(lines[i])
  out[#out + 1] = "<" .. tag .. ">"
  while lines[i] do
    local indent, kind, text = listItem(lines[i])
    if not indent or indent < depth or (indent == depth and kind ~= tag) then break end
    if indent > depth then
      i = parseList(lines, i, out)
      out[#out + 1] = "</li>"
    else
      i = i + 1
      out[#out + 1] = "<li>" .. inline(text)
      local nextIndent = lines[i] and listItem(lines[i])
      if not nextIndent or nextIndent <= depth then out[#out] = out[#out] .. "</li>" end
    end
  end
  out[#out + 1] = "</" .. tag .. ">"
  return i
end

local function parseFence(lines, i, out)
  local language = lines[i]:match("^```(%w*)")
  local code = {}
  i = i + 1
  while lines[i] and not lines[i]:find("^```") do
    code[#code + 1] = escape(lines[i])
    i = i + 1
  end
  local class = language ~= "" and ' class="language-' .. language .. '"' or ""
  out[#out + 1] = "<pre><code" .. class .. ">" .. table.concat(code, "\n") .. "</code></pre>"
  return i + 1
end

local function parseQuote(lines, i, out)
  local quoted = {}
  while lines[i] and lines[i]:find("^>") do
    quoted[#quoted + 1] = lines[i]:gsub("^>%s?", "")
    i = i + 1
  end
  out[#out + 1] = "<blockquote>\n" .. convert(quoted) .. "\n</blockquote>"
  return i
end

local function startsBlock(line)
  return line:find("^#") or line:find("^```") or line:find("^>") or listItem(line)
end

function convert(lines)
  local out, i = {}, 1
  while i <= #lines do
    local line = lines[i]
    local marks, title = line:match("^(#+)%s+(.-)%s*#*$")
    if line:find("^%s*$") then
      i = i + 1
    elseif marks then
      out[#out + 1] = string.format('<h%d id="%s">%s</h%d>', #marks, slug(title), inline(title), #marks)
      i = i + 1
    elseif line:find("^```") then
      i = parseFence(lines, i, out)
    elseif line:find("^>") then
      i = parseQuote(lines, i, out)
    elseif line:find("^%-%-%-+$") then
      out[#out + 1] = "<hr>"
      i = i + 1
    elseif listItem(line) then
      i = parseList(lines, i, out)
    else
      local paragraph = {}
      repeat
        paragraph[#paragraph + 1] = lines[i]:gsub("^%s+", "")
        i = i + 1
      until not lines[i] or lines[i]:find("^%s*$") or startsBlock(lines[i])
      out[#out + 1] = "<p>" .. inline(table.concat(paragraph, "\n")) .. "</p>"
    end
  end
  return table.concat(out, "\n")
end

local function splitLines(text)
  local lines = {}
  for line in (text .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
  return lines
end

local template = [[
# Release $n: what's new & changed

This release of **Tern** brings a *faster* parser, see the [guide](docs/guide-$n.html)
and the [tracker](https://example.org/issues?milestone=$n). Set `cache <size>` to
at least `$n` when files are "large"; the old _default_ was too small.

## Upgrade steps

1. Stop the server with `tern stop --wait`
2. Replace the files
   - binaries under `bin/`
   - **all** templates, if you changed them
3. Run `tern migrate` & check the log

> Do *not* skip a version.
> The migration from $n needs:
> - a backup
> - some patience

```lua
local tern = require "tern"
if tern.version < $n then error("too old & slow") end
```

---

### Thanks to everybody
![logo](img/logo-$n.png) Contributors sent $n patches. We merged most of them,
rewrote a few, and **really** appreciate the help: file_names_like_this stay as they are.
]]

local N = tonumber(arg and arg[1]) or 2800
local bytes, tags, check = 0, 0, 0
for n = 1, N do
  local html = convert(splitLines((template:gsub("%$n", tostring(n)))))
  bytes = bytes + #html
  local _, count = html:gsub("<%a", "")
  tags = tags + count
  for i = 1, #html, 97 do check = (check * 31 + html:byte(i)) % 1000003 end
end
print(string.format("markdown documents=%d bytes=%d tags=%d check=%d", N, bytes, tags, check))
