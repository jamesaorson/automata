HOST ?= heron
NIX_IMAGE ?= nixos/nix:2.36.0
NIX_VOLUME ?= automata-nix
NIX_PLATFORM ?= linux/arm64

EXTRA_FLAGS := --extra-experimental-features "nix-command flakes" \
	--extra-substituters "https://nixos-raspberrypi.cachix.org" \
	--extra-trusted-public-keys "nixos-raspberrypi.cachix.org-1:4iMO9LXa8BqhU+Rpg6LQKiGa2lsNh/j2oiYLNOQ5sPI="

UNAME_S := $(shell uname -s)
HAVE_NIX := $(shell command -v nix 2>/dev/null)

ifeq ($(UNAME_S)-$(if $(HAVE_NIX),yes,no),Linux-yes)
NIX_RUN = $(1)
else
NIX_RUN = docker run --rm --platform $(NIX_PLATFORM) \
	-v $(NIX_VOLUME):/nix \
	-v "$(CURDIR)":/work \
	-w /work \
	-e GIT_CONFIG_COUNT=1 \
	-e GIT_CONFIG_KEY_0=safe.directory \
	-e GIT_CONFIG_VALUE_0=/work \
	$(NIX_IMAGE) sh -c '$(1)'
endif

.PHONY: build image build/clis check fix update clean

build: ## Build the NixOS system toplevel for HOST
	$(call NIX_RUN,nix $(EXTRA_FLAGS) build .#nixosConfigurations.$(HOST).config.system.build.toplevel -o result-$(HOST))

image: ## Build and copy the compressed SD card image for HOST
	mkdir -p build
	$(call NIX_RUN,nix $(EXTRA_FLAGS) build .#sd-image-$(HOST) -o result-sd-$(HOST) && cp -f result-sd-$(HOST)/sd-image/*.img.zst build/$(HOST).img.zst && chmod 0644 build/$(HOST).img.zst)

build/clis: ## Build the custom AI CLI derivations
	$(call NIX_RUN,nix $(EXTRA_FLAGS) build .#agy -o result-agy && nix $(EXTRA_FLAGS) build .#grok-cli -o result-grok && nix $(EXTRA_FLAGS) build .#t3-cli -o result-t3)

check: ## Run flake checks (lint and script tests)
	$(call NIX_RUN,nix $(EXTRA_FLAGS) flake check)

fix: ## Format Nix files
	$(call NIX_RUN,nix $(EXTRA_FLAGS) fmt)

update: ## Update flake.lock
	$(call NIX_RUN,nix $(EXTRA_FLAGS) flake update)

clean: ## Remove local build symlinks and image artifacts
	rm -rf result result-* build
