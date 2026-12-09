# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
#
#   make          build/libas02dma.a, build/libas02dma.so and the build/as02dma tool
#   make test     unit tests against the mock card (no hardware, no root)
#   make test-san the same tests under AddressSanitizer and UBSan
#   make install  PREFIX=/usr/local

CC      ?= cc
CFLAGS  ?= -O2 -g
# Required flags, kept apart so `make CFLAGS=...` cannot drop them.
ALL_CFLAGS := -std=c11 -Wall -Wextra -Wpedantic -Werror -fPIC -Iinclude $(CFLAGS)
PREFIX  ?= /usr/local
BUILD   := build

LIB_SRC := src/core.c src/mock.c src/vfio.c
LIB_OBJ := $(LIB_SRC:src/%.c=$(BUILD)/%.o)

.PHONY: all test test-san install clean
all: $(BUILD)/libas02dma.a $(BUILD)/libas02dma.so $(BUILD)/as02dma

$(BUILD)/%.o: src/%.c include/as02dma.h src/internal.h | $(BUILD)
	$(CC) $(ALL_CFLAGS) -c -o $@ $<

$(BUILD)/libas02dma.a: $(LIB_OBJ)
	$(AR) rcs $@ $^

$(BUILD)/libas02dma.so: $(LIB_OBJ)
	$(CC) $(CFLAGS) -shared -o $@ $^

$(BUILD)/as02dma: tools/as02dma.c $(BUILD)/libas02dma.a
	$(CC) $(ALL_CFLAGS) -o $@ $^

$(BUILD)/test_as02dma: tests/test_as02dma.c $(BUILD)/libas02dma.a
	$(CC) $(ALL_CFLAGS) -Isrc -o $@ $^

test: all $(BUILD)/test_as02dma
	$(BUILD)/test_as02dma
	$(BUILD)/as02dma --mock test

# The same tests built with AddressSanitizer and UBSan, in their own build directory.
SAN_CFLAGS := -O1 -g -fno-omit-frame-pointer -fsanitize=address,undefined -fno-sanitize-recover=all
test-san:
	$(MAKE) BUILD=$(BUILD)/san CFLAGS="$(SAN_CFLAGS)" test

install: all
	install -D -m 0644 include/as02dma.h $(DESTDIR)$(PREFIX)/include/as02dma.h
	install -D -m 0644 $(BUILD)/libas02dma.a $(DESTDIR)$(PREFIX)/lib/libas02dma.a
	install -D -m 0755 $(BUILD)/libas02dma.so $(DESTDIR)$(PREFIX)/lib/libas02dma.so
	install -D -m 0755 $(BUILD)/as02dma $(DESTDIR)$(PREFIX)/bin/as02dma

$(BUILD):
	mkdir -p $@

clean:
	rm -rf $(BUILD)
