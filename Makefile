# cmake-repl: plain GNU make build. No generated files. No network.
# Dev build: vendored Lua 5.2.4 in lua52/. Release build: system Lua.
#   make USE_SYSTEM_LUA=1 LUA_CFLAGS=... LUA_LIBS=...
# Any -D<name>=<value> CMake flag is accepted by the tool itself; this
# Makefile only needs CC, CFLAGS, CPPFLAGS, LDFLAGS from the environment.

CC ?= cc
CFLAGS ?= -O3 -g
CPPFLAGS ?=
LDFLAGS ?=
PREFIX ?= /usr/local

USE_SYSTEM_LUA ?=
LUA_DIR := lua52
LUA_SRCS := $(filter-out $(LUA_DIR)/lua.c $(LUA_DIR)/luac.c $(LUA_DIR)/print.c,$(wildcard $(LUA_DIR)/*.c))
LUA_OBJS := $(LUA_SRCS:.c=.o)

SRCS := src/main.c src/probe.c src/engine.c src/emit.c
OBJS := $(SRCS:.c=.o)

all: cmake-repl

cmake-repl: $(OBJS) $(if $(USE_SYSTEM_LUA),,$(LUA_OBJS))
	$(CC) $(LDFLAGS) -o $@ $(OBJS) $(if $(USE_SYSTEM_LUA),$(LUA_LIBS),$(LUA_OBJS)) -lm -ldl

src/%.o: src/%.c
	$(CC) $(CPPFLAGS) $(CFLAGS) $(if $(USE_SYSTEM_LUA),$(LUA_CFLAGS),-I$(LUA_DIR)) -Isrc -c $< -o $@

$(LUA_DIR)/%.o: $(LUA_DIR)/%.c
	$(CC) $(CPPFLAGS) $(CFLAGS) -I$(LUA_DIR) -DLUA_USE_POSIX -c $< -o $@

install: all
	mkdir -p $(DESTDIR)$(PREFIX)/bin $(DESTDIR)$(PREFIX)/share/cmake-repl/modules
	install -m 755 cmake-repl $(DESTDIR)$(PREFIX)/bin/cmake-repl
	install -m 644 modules/*.cmake $(DESTDIR)$(PREFIX)/share/cmake-repl/modules/
	install -m 644 src/eval.lua $(DESTDIR)$(PREFIX)/share/cmake-repl/
	ln -sf cmake-repl $(DESTDIR)$(PREFIX)/bin/cmake

clean:
	rm -f $(OBJS) $(LUA_OBJS) cmake-repl

.PHONY: all install clean
