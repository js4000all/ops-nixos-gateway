.DEFAULT_GOAL := help
.NOTPARALLEL:
.PHONY: help iso test test-config test-keys test-vm test-vm-alt

COMPOSE ?= docker compose
VM_COMPOSE = $(COMPOSE) -f compose.yaml -f compose.vm-test.yaml

help:
	@printf '%s\n' \
	  'make iso          Build installer ISO' \
	  'make test         Run all checks (VM tests require KVM)' \
	  'make test-config  Check IPv4 configuration (no KVM)' \
	  'make test-keys    Check public-key input (host ssh-keygen)' \
	  'make test-vm      Run boundary VM test with default addresses' \
	  'make test-vm-alt  Run boundary VM test with alternate addresses'

iso:
	$(COMPOSE) run --rm build

test: test-config test-keys test-vm test-vm-alt

test-config:
	$(COMPOSE) run --rm --entrypoint nix build build path:.#checks.x86_64-linux.gateway-network-options -L

test-keys:
	sh tests/access-input.sh

test-vm:
	$(VM_COMPOSE) run --rm build build path:.#checks.x86_64-linux.gateway-boundary -L

test-vm-alt:
	$(VM_COMPOSE) run --rm build build path:.#checks.x86_64-linux.gateway-boundary-alternate -L
