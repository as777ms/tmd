PREFIX  ?= /usr/local
BINDIR  := $(DESTDIR)$(PREFIX)/bin
LIBDIR  := $(DESTDIR)$(PREFIX)/lib/tmd
DOCDIR  := $(DESTDIR)$(PREFIX)/share/doc/tmd
LICDIR  := $(DESTDIR)$(PREFIX)/share/licenses/tmd

.PHONY: all test lint install uninstall

all: test

test:
	@bash tests/test_runner.sh

lint:
	@shellcheck -P . -x bin/tmd tests/*.sh

install:
	install -Dm755 bin/tmd "$(BINDIR)/tmd"
	install -dm755 "$(LIBDIR)"
	install -m644 lib/*.sh lib/*.awk "$(LIBDIR)/"
	install -Dm644 README.md "$(DOCDIR)/README.md"
	install -Dm644 LICENSE "$(LICDIR)/LICENSE"

uninstall:
	rm -f "$(BINDIR)/tmd"
	rm -rf "$(LIBDIR)" "$(DOCDIR)" "$(LICDIR)"
