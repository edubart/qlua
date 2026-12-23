/*
** winhost.c -- a host of the library on 64-bit Windows: errors, yields and
** coroutine.close from C functions that compiled code calls, floats alive in
** C across a call of Lua (xmm6-xmm15), eight threads with a state each, and
** N states at once.  Every line must be the same with LUA_JIT=0 and
** LUA_JIT_THRESHOLD=0 ("thread" lines: in any order).
**   x86_64-w64-mingw32-gcc -O2 -I. testes-jit/winhost.c liblua.a -lm -static -o h.exe
**   LUA_JIT_THRESHOLD=0 wine h.exe 160
*/
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
static int cerr (lua_State *L) { return luaL_error(L, "cerr %d", (int)lua_tointeger(L, 1)); }
static int cyieldk (lua_State *L, int s, lua_KContext k) { (void)s; lua_pushinteger(L, (lua_Integer)k + lua_gettop(L)); return 1; }
static int cyield (lua_State *L) { lua_settop(L,1); return lua_yieldk(L, 1, 7, cyieldk); }
static int ccall (lua_State *L) { int r = lua_pcall(L, lua_gettop(L) - 1, 0, 0); if (r) lua_pushfstring(L, "E:%s", lua_tostring(L,-1)); else lua_pushliteral(L,"ok"); return 1; }
/* does an FP value live across a call into Lua survive (xmm6-15)? */
static int cfp (lua_State *L) {
  volatile double v[8]; double a[8]; int i; for (i=0;i<8;i++) v[i]=i*1.25+lua_tonumber(L,1); for (i=0;i<8;i++) a[i]=v[i];
  lua_pushvalue(L,2); lua_pushvalue(L,1); lua_call(L,1,1);
  { double s = a[0]+2*a[1]+3*a[2]+4*a[3]+5*a[4]+6*a[5]+7*a[6]+8*a[7]; lua_pushnumber(L, s + lua_tonumber(L,-1)); } return 1; }
static const char *prog =
"local cerr,cyield,ccall,cfp=...\n"
"local n=0\n"
"local function g(i) if i%3==0 then cerr(i) end return i end\n"
"for i=1,3000 do local ok,m=pcall(g,i) if not ok then n=n+#m end end\n"
"for i=1,3000 do local r=ccall(g,i) n=n+#r end\n"
"local co=coroutine.wrap(function() local s=0 for i=1,1e9 do s=s+cyield(i) end end)\n"
"for i=1,3000 do n=n+co(i) end\n"
"for i=1,500 do local c=coroutine.create(function(a) local t<close> =setmetatable({},{__close=function() n=n+1; if a%2==0 then error('c') end end}) for k=1,1e9 do cyield(k) end end)\n"
" for k=1,5 do coroutine.resume(c,i) end local ok,e=coroutine.close(c) n=n+(ok and 1 or 2) end\n"
"local function h(x) local a,b,c,d,e,f=x,x+1.5,x+2.5,x*2.0,x*3.0,x*0.5 for i=1,20 do a=a+b;b=b+c*0.5;c=c+d*0.25;d=d-e*0.125;e=e+f;f=f*1.01 end return a+b+c+d+e+f end\n"
"for i=1,500 do n=n+cfp(i+0.5,h) end\n"
"return string.format('%.10g',n)\n";
static lua_State *mk (void) { lua_State *L = luaL_newstate(); if (!L) return NULL; luaL_openlibs(L); return L; }
static int run (lua_State *L, char *out) {
  if (luaL_loadstring(L, prog)) return -1;
  lua_pushcfunction(L,cerr); lua_pushcfunction(L,cyield); lua_pushcfunction(L,ccall); lua_pushcfunction(L,cfp);
  if (lua_pcall(L,4,1,0)) { strncpy(out, lua_tostring(L,-1), 99); lua_pop(L,1); return -2; }
  strncpy(out, lua_tostring(L,-1), 99); lua_pop(L,1); return 0; }
static DWORD WINAPI th (LPVOID p) { char o[100]=""; int i, r=0; lua_State *L; for (i=0;i<6 && !r;i++) { L=mk(); r=run(L,o); lua_close(L);} printf("thread %d: %s\n", r, o); (void)p; return 0; }
int main (int argc, char **argv) {
  char o[100]=""; int i, m = argc>1 ? atoi(argv[1]) : 0; HANDLE h[8]; lua_State *S[400];
  setvbuf(stdout,NULL,_IONBF,0);
  { lua_State *L=mk(); int r=run(L,o); printf("main %d %s\n", r, o); lua_close(L);}
  for (i=0;i<8;i++) h[i]=CreateThread(NULL,0,th,NULL,0,NULL);
  WaitForMultipleObjects(8,h,TRUE,INFINITE);
  { MEMORYSTATUSEX a,b; a.dwLength=b.dwLength=sizeof a; GlobalMemoryStatusEx(&a);
  for (i=0;i<m;i++) { S[i]=mk(); if (!S[i]) { printf("no state %d\n", i); break; } if (run(S[i],o)) { printf("state %d: %s\n", i, o); } }
  GlobalMemoryStatusEx(&b); printf("%d states ok, last %s, virtual used %lld MB\n", i, o, (long long)(a.ullAvailVirtual-b.ullAvailVirtual)>>20);
  while (i>0) lua_close(S[--i]); GlobalMemoryStatusEx(&b); printf("after close %lld MB\n", (long long)(a.ullAvailVirtual-b.ullAvailVirtual)>>20); }
  return 0; }
