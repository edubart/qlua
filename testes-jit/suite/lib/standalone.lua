-- lua.c: options, arguments, exit status, the interactive mode.  Runs 'lua'
-- (found in PATH, with this process's environment) through a shell.
-- release only: an exit without closing the state stops the test library
local function sh(cmd, input)
  local f
  if input then f = io.popen("printf '" .. input:gsub("'", "'\\''"):gsub("%%", "%%%%"):gsub("\n", "\\n") .. "' | lua " .. cmd .. " 2>&1") else f = io.popen("lua " .. cmd .. " 2>&1 </dev/null") end
  local out = f:read "a"; local ok, how, code = f:close()
  print("$ lua " .. cmd); io.write((out:gsub("0x%x+", "PTR"))); print(ok, how, code)
end
local name = os.tmpname()
local f = io.open(name, "w"); f:write "#!shebang\nprint(#arg, arg[1], arg[2], ...) if arg[1] == 'fail' then error('failed', 0) elseif arg[1] == 'obj' then error(setmetatable({}, {__tostring = function() return 'object' end})) elseif arg[1] == 'nil' then error() elseif arg[1] == 'exit' then os.exit(false) end return 5"; f:close()
for _, a in ipairs{"", " a 'b c'", " fail", " obj", " nil", " exit"} do local g = io.popen("lua " .. name .. a .. " 2>&1"); local s = g:read "a"; print(a, (s:gsub(name:gsub("%p", "%%%0"), "TMP")), g:close()) end
os.remove(name)
sh "-v"; sh [[-e "print(1)" -e "print(2)"]]; sh [[-e"x=5" -e "print(x, arg[0], arg[-1])"]]; sh [[-e "print(" ]]; sh [[-e "error 'x'"]]; sh [[-e "error()"]]; sh [[-e "error({})"]]; sh "-l math -e 'print(math.pi)'"; sh "-l m=math -e 'print(m.pi)'"; sh "-lnosuchmodule"; sh "-x"; sh "-e"; sh "-l"; sh "nosuchfile.lua"
sh "-E -e 'print(package.path)'"; sh [[-W -e "warn 'on'"]]; sh [[-e "warn 'off'"]]; sh("-", "print('stdin', ...)"); sh("- a b", "print('stdin', ...)"); sh("", "print(1)\nerror('e')"); sh "-- -x"; sh "-ie"; sh "-E-"
sh("-i", "1 + 1\nx = 5\nx, 'two'\nfor i = 1, 2 do\nprint(i) end\nprint(\n)\nx x\nerror('oops')\nreturn 7\nlocal t = nil; t.x = 1\nerror({})\n= 3\nos.exit(4)\n"); sh([[-i -e "_PROMPT = 'P>'; _PROMPT2 = 'Q>'"]], "print('a',\n'b')\n")
sh [[-e "local t <close> = setmetatable({}, {__close = function() print 'closed' end}) print 'body'"]]; sh [[-e "setmetatable({}, {__gc = function() print 'gc' end}) os.exit(true, true)"]]; sh [[-e "io.stdout:close()"]]; sh [[-e "string.rep('x', -1)" -e "coroutine.wrap(function() error 'in co' end)()"]]
