# Every target uses the pinned toolchain in .toolchain/ (see `make bootstrap`).
TRUSS := .toolchain/truss/bin/truss
CONTRACT := lib/plainhttp/server
PROVIDER := lib/plainhttp/server/reactor
APP := apps/echo-server
BINARY := build/echo-server
SOURCES = $(shell find apps lib -name '*.truss' -not -path '*/packages/*')

.PHONY: help bootstrap deps check build test e2e verify fmt fmt-check run clean

help:
	@echo "make bootstrap  install the pinned Truss toolchain into .toolchain/"
	@echo "make deps       restore dependency stores, refresh locks and proof evidence"
	@echo "make check      verify sources and published proofs without building"
	@echo "make build      build $(BINARY)"
	@echo "make test       run the Truss test suites (library and application)"
	@echo "make e2e        run the curl end-to-end suite against the built binary"
	@echo "make verify     everything: fmt-check, check, test, e2e"
	@echo "make fmt        format the Truss sources"
	@echo "make run        build and run the server (PORT, ECHO_HOST, ...)"

bootstrap:
	sh scripts/bootstrap-toolchain.sh

deps:
	sh scripts/lock.sh

check:
	$(TRUSS) check $(CONTRACT)
	$(TRUSS) check $(PROVIDER)
	$(TRUSS) proof check $(CONTRACT)
	$(TRUSS) proof check $(PROVIDER)
	$(TRUSS) check $(APP)

build:
	@mkdir -p build
	$(TRUSS) build $(APP) -o $(BINARY)

test:
	$(TRUSS) test $(CONTRACT)
	$(TRUSS) test $(APP)

e2e: build
	bash scripts/e2e.sh $(BINARY)

verify: fmt-check check test e2e

fmt:
	$(TRUSS) format $(SOURCES)

fmt-check:
	$(TRUSS) format --check $(SOURCES)

run: build
	./$(BINARY)

clean:
	rm -rf build
	find apps lib -type d \( -name build -o -name packages \) -prune -exec rm -rf {} +
