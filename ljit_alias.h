/*
** $Id: ljit_alias.h $
** Copy-and-patch JIT: another name for a C function, for the libraries
** (their functions are static, and compiled code looks for some of them)
** See Copyright Notice in lua.h
*/

#ifndef ljit_alias_h
#define ljit_alias_h

#if defined(__MACH__)	/* (no attribute 'alias' there) */
#define JIT_ALIAS(new,old)  \
	LUAI_FUNC int new (lua_State *L);  \
	__asm__(".private_extern _" #new "\n.globl _" #new  \
	        "\n.set _" #new ", _" #old)
#else
#define JIT_ALIAS(new,old)  \
	LUAI_FUNC int new (lua_State *L) __attribute__((alias(#old)))
#endif

#endif
