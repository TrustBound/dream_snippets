# dream_snippets Makefile

.PHONY: test build format check check-snippets check-standards docs clean

# Run the tests with line coverage (fails below 100%)
test:
	@gleam test

# Build the package
build:
	@gleam build

# Format code
format:
	@gleam format src test standards/dev

# Format check, build, tests, docs build and snippet check (what CI runs)
check:
	@sh scripts/check.sh
	@$(MAKE) check-standards

check-standards:
	@gleam format --check standards/dev
	@cd standards && gleam run -m our_standards -- check --all --exceptions $(if $(BASE),--base=$(BASE))

# Check that each code block in the docs matches a tested snippet
check-snippets:
	@gleam run -m dream_snippets

# Generate documentation
docs:
	@gleam docs build

# Clean build artifacts
clean:
	@gleam clean
	@rm -f erl_crash.dump
