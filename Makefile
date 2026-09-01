.PHONY: test build check clean

test:
	./scripts/test.sh

build:
	./build.sh

check: test build

clean:
	rm -rf "$(CURDIR)/.build" "$(CURDIR)/parser-tests"
