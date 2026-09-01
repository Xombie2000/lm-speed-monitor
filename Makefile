.PHONY: test build check clean

test:
	zsh ./scripts/test.sh

build:
	zsh ./build.sh

check: test build

clean:
	rm -rf "$(CURDIR)/.build" "$(CURDIR)/parser-tests"
