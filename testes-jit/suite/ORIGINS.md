# Code of other authors in this suite

All of it was taken on 2026-12-22 from the default branch at the commit given (Teal: the release).
Each directory of `_vendor` has the licence of its author. "Stripped": documentation comments are
removed (the compiled code is the same). Other changes are marked `qlua:` in the files. The tests of each library
that are here run in `libs/<name>.lua`.

| directory | what | author | licence | commit | KB | changes |
|:---|:---|:---|:---|:---|---:|:---|
| fennel | Fennel, a Lisp compiled to Lua: `fennel.lua` made from its sources, and most of its tests | Calvin Rose and contributors (git.sr.ht/~technomancy/fennel) | MIT | c3f18c2ecf | 434 | the test library `faith` is replaced; tests that need a shell or its source tree are left out |
| teal | the Teal compiler, typed Lua | Hisham Muhammad and contributors (github.com/teal-language/tl) | MIT | v0.13.2 | 292 | none; the programs it compiles are ours |
| penlight | Penlight: collections, strings, templates, lexer, pretty printer | Steve Donovan, David Manura, Thijs Schreijer (github.com/lunarmodules/Penlight) | MIT | edd8e20557 | 246 | part of the modules, stripped |
| lulpeg | LuLPeg, LPeg in pure Lua, and LPeg's tests | Pierre-Yves Gérardy; tests: Roberto Ierusalimschy (github.com/pygy/LuLPeg) | Romantic WTF; tests MIT | f07f5be09d | 129 | stripped |
| argparse | command line parser | Peter Melnichenko, Paul Ouellette (github.com/luarocks/argparse) | MIT | a5ab54f816 | 106 | stripped; part of the tests |
| bint | lua-bint, integers of fixed width | Eduardo Bart (github.com/edubart/lua-bint) | MIT | 0b185bf32c | 73 | stripped; a check of the time is left out |
| luafun | Lua Fun, iterators | Roman Tsisyk (github.com/luafun/luafun) | MIT | 057ede73d7 | 62 | stripped |
| msgpack | lua-MessagePack | François Perrad (framagit.org/fperrad/lua-MessagePack) | MIT | a9e3b1f98e | 39 | none |
| middleclass | classes | Enrique García Cota (github.com/kikito/middleclass) | MIT | 359f0e2742 | 35 | no `__ipairs` |
| markdown | markdown.lua | Niklas Frykholm, Peter Melnichenko (github.com/mpeterv/markdown) | MIT | 8c09109924 | 31 | a loop variable is no longer assigned to; no command line |
| inspect | inspect.lua | Enrique García Cota (github.com/kikito/inspect.lua) | MIT | a8ca3120df | 26 | none |
| json | json.lua | rxi (github.com/rxi/json.lua) | MIT | dbf4b2dd2e | 16 | none |
| slaxml | SLAXML, XML | Gavin Kistner (github.com/Phrogz/SLAXML) | MIT | 756ffad03d | 13 | stripped |
| etlua | templates | Leaf Corcoran (github.com/leafo/etlua) | MIT | 8dda2e5aeb | 10 | none |
| serpent | serializer | Paul Kulchenko (github.com/pkulchenko/serpent) | MIT | 139fc18263 | 10 | none |
| harness | the assertions of lua-Harness, used by msgpack | François Perrad (framagit.org/fperrad/lua-Harness) | MIT | fecd7872cf | 6 | none |

`bugs/luau-native.lua` is adapted from Luau, `tests/conformance/native.luau`, commit 658989e5a6 (MIT, Roblox
Corporation and Lua.org; github.com/luau-lang/luau). `bugs/lua-history.lua` was written after the public list of bugs of
Lua (lua.org/bugs.html). `_vendor/busted.lua` is ours: the part of busted that the specs need.

Looked at and not taken: LuaJIT-test-cleanup (it has no licence); the test files of lua-Harness, gopher-lua, Ravi,
MoonSharp and the rest of Luau (one-line assertions, or the tests of Lua 5.1, which `testes/` has in their
newest form).
