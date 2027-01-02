.PHONY: help check test lint lint-stylua lint-selene format release

help:
	@echo "Usage: make <target>"
	@echo ""
	@echo "  check        lint and test"
	@echo "  test         run specs with busted"
	@echo "  lint         run stylua and selene checks"
	@echo "  lint-stylua  check formatting with stylua"
	@echo "  lint-selene  lint with selene"
	@echo "  format       format with stylua"
	@echo "  release      create the release commit on main"

check: lint test

test:
	eval "$$(luarocks --lua-version=5.1 path)" && luarocks --lua-version=5.1 test --local

lint: lint-stylua lint-selene

lint-stylua:
	stylua --check lua plugin spec

lint-selene:
	selene lua plugin spec

format:
	stylua lua plugin spec

release:
	./scripts/release.sh
