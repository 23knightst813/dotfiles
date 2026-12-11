CC          ?= cc
CFLAGS      ?= -O2 -Wall -Wextra -Werror -std=c99
DBUS_CFLAGS := $(shell pkg-config --cflags dbus-1)
DBUS_LIBS   := $(shell pkg-config --libs dbus-1)
PREFIX      ?= $(HOME)/.local

bt-agent: bt-agent.c
	$(CC) $(CFLAGS) $(DBUS_CFLAGS) -o $@ $< $(DBUS_LIBS)

install: bt-agent
	install -Dm755 bt-agent $(PREFIX)/bin/bt-agent

clean:
	rm -f bt-agent

.PHONY: install clean
