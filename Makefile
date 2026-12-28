# cfake: plain GNU make build. No network. eval.lua is embedded
# at build time by a HOSTCC-compiled bin2c tool (see below).
# Dev build: vendored Lua 5.2.4 in lua52/. Release build: system Lua.
#   make USE_SYSTEM_LUA=1 LUA_CFLAGS=... LUA_LIBS=...
# LuaJIT build (fastest on a slow host; needs luajit headers + lib):
#   make USE_LUAJIT=1 LUAJIT_CFLAGS="-I/usr/include/luajit-2.1" LUAJIT_LIBS="-lluajit-5.1"
#   sabotage chroot: LUAJIT_CFLAGS="-I/include/luajit-2.1" LUAJIT_LIBS="-lluajit-5.1"
# LuaJIT is 5.1 + 5.2 extensions. eval.lua runs on it unchanged except the
# bit32 shim (LuaJIT bit is signed; the shim normalizes to unsigned).
# Set LUAJIT_DISABLE_JIT=1 in the environment to run the interpreter only.
# Any -D<name>=<value> CMake flag is accepted by the tool itself; this
# Makefile only needs CC, CFLAGS, CPPFLAGS, LDFLAGS from the environment.

CC ?= cc
CFLAGS ?= -O3 -g
CPPFLAGS ?=
LDFLAGS ?= -static
PREFIX ?= /usr/local
# Baked-in install prefix for the runtime module lookup (engine.c).
BUILTIN_PREFIX ?= $(PREFIX)
# Host compiler for build-time tools (bin2c). Cross builds keep the
# target CC for the product and HOSTCC for the tool.
HOSTCC ?= cc
HOSTCXX ?= c++
BIN2C := tools/bin2c
FAKECC := tools/fakecc tools/fake++

USE_SYSTEM_LUA ?=
USE_LUAJIT ?=
LUAJIT_CFLAGS ?=
LUAJIT_LIBS ?=

-include config.mak

LUA_DIR := lua52
LUA_SRCS := $(filter-out $(LUA_DIR)/lua.c $(LUA_DIR)/luac.c $(LUA_DIR)/print.c,$(wildcard $(LUA_DIR)/*.c))
LUA_OBJS := $(LUA_SRCS:.c=.o)

SRCS := src/main.c src/probe.c src/engine.c src/emit.c src/ere.c src/hash.c
OBJS := $(SRCS:.c=.o)

all: cfake $(FAKECC)

src/version.h: VERSION FORCE
	@sh tools/make-version.sh

ifeq ($(USE_LUAJIT),1)
cfake: $(OBJS) src/eval_data.o
	$(CC) $(LDFLAGS) -o $@ $(OBJS) src/eval_data.o $(LUAJIT_LIBS) -lm -ldl
else ifeq ($(USE_SYSTEM_LUA),1)
cfake: $(OBJS) src/eval_data.o
	$(CC) $(LDFLAGS) -o $@ $(OBJS) src/eval_data.o $(LUA_LIBS) -lm -ldl
else
cfake: $(OBJS) src/eval_data.o $(LUA_OBJS)
	$(CC) $(LDFLAGS) -o $@ $(OBJS) src/eval_data.o $(LUA_OBJS) -lm -ldl
endif

ifeq ($(USE_LUAJIT),1)
LUA_INCS := $(LUAJIT_CFLAGS)
else ifeq ($(USE_SYSTEM_LUA),1)
LUA_INCS := $(LUA_CFLAGS)
else
LUA_INCS := -I$(LUA_DIR)
endif

src/%.o: src/%.c src/version.h
	$(CC) $(CPPFLAGS) -DBUILTIN_PREFIX='"$(BUILTIN_PREFIX)"' $(CFLAGS) $(LUA_INCS) -Isrc -c $< -o $@

src/eval_data.o: src/eval_data.c
	$(CC) $(CPPFLAGS) $(CFLAGS) -c $< -o $@

$(LUA_DIR)/%.o: $(LUA_DIR)/%.c
	$(CC) $(CPPFLAGS) $(CFLAGS) -I$(LUA_DIR) -DLUA_USE_POSIX -c $< -o $@

# Object files do not record the Lua flavour. A plain make after a
# USE_LUAJIT=1 build reuses LuaJIT objects and then misses the Lua
# library. Record the flavour in .lua-flavour; when it changes, rebuild
# every object against the new headers.
LUA_FLAVOUR := $(if $(USE_LUAJIT),luajit,$(if $(USE_SYSTEM_LUA),system,vendored))
_STORED_FLAVOUR := $(shell cat .lua-flavour 2>/dev/null)
ifneq ($(_STORED_FLAVOUR),$(LUA_FLAVOUR))
$(OBJS): FORCE
cfake: .lua-flavour
endif
# Real file, rewritten only when the flavour text changes, so an
# unchanged flavour does not force a relink on every make run.
.lua-flavour: FORCE
	@printf '%s\n' '$(LUA_FLAVOUR)' > .lua-flavour.tmp; \
	 if cmp -s .lua-flavour.tmp .lua-flavour; then rm -f .lua-flavour.tmp; \
	 else mv .lua-flavour.tmp .lua-flavour; fi
FORCE:

# Embed eval.lua as a C array. Works for every Lua flavour: the bytes
# stay source text, so LuaJIT and Lua 5.2 both read them. No bytecode.
src/eval_data.c: src/eval.lua $(BIN2C)
	$(BIN2C) src/eval.lua $@ cfake_eval_lua

$(BIN2C): tools/bin2c.c
	$(HOSTCC) $(CPPFLAGS) -O2 -o $@ $<

$(FAKECC): tools/fakecc.c
	$(HOSTCC) $(CPPFLAGS) -O3 -static -o $@ $<

install: all
	mkdir -p $(DESTDIR)$(PREFIX)/bin $(DESTDIR)$(PREFIX)/share/cfake/modules/Internal
	install -m 755 cfake $(DESTDIR)$(PREFIX)/bin/cfake
	install -m 644 modules/*.cmake $(DESTDIR)$(PREFIX)/share/cfake/modules/
	install -m 644 modules/Internal/*.cmake $(DESTDIR)$(PREFIX)/share/cfake/modules/Internal/
	install -m 644 modules/CMakeConfigurableFile.in $(DESTDIR)$(PREFIX)/share/cfake/modules/
	ln -sfn modules $(DESTDIR)$(PREFIX)/share/cfake/Modules
	ln -sf cfake $(DESTDIR)$(PREFIX)/bin/cmake
	ln -sf cfake $(DESTDIR)$(PREFIX)/bin/cpack

clean:
	rm -f $(OBJS) src/eval_data.o src/eval_data.c $(LUA_OBJS) cfake $(BIN2C) $(FAKECC) .lua-flavour .lua-flavour.tmp src/version.h

.PHONY: all install clean
