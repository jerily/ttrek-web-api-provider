PREFIX ?= /usr/local
TCLSH ?= tclsh9.1
PACKAGE_DIR = $(DESTDIR)$(PREFIX)/lib/ttrek-web-api-provider0.1.1

.PHONY: install test
install:
	install -d "$(PACKAGE_DIR)"
	cp -R pkgIndex.tcl LICENSE app.json README.md library templates sql "$(PACKAGE_DIR)/"

test:
	@set -e; for file in tests/*.test; do "$(TCLSH)" "$$file"; done
