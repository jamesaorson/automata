HOST ?= heron
TARGET ?= james@$(HOST).local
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

.PHONY: build image build/clis check fix update deploy status rollback clean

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

deploy: ## Build HOST from this checkout and switch TARGET to it over SSH
	@command -v nixos-rebuild >/dev/null 2>&1 || { \
		echo "nixos-rebuild not found; run this from NixOS, or from Linux with Nix inside: nix shell nixpkgs#nixos-rebuild-ng" >&2; \
		echo "To deploy the published main branch instead: ssh $(TARGET) sudo systemctl start automata-auto-upgrade.service" >&2; \
		exit 1; }
	nixos-rebuild switch --flake .#$(HOST) --target-host $(TARGET) --sudo

# sudo lets automata-is-busy query the T3 threads of the configured user.
status: ## Show the revision, busy state, upgrade timer, and recent upgrade logs of TARGET
	@ssh $(TARGET) ' \
		echo "== revision"; cat /etc/automata-flake-rev; echo; \
		echo "== activity"; \
		if ! command -v automata-is-busy >/dev/null; then echo "unknown: automata-is-busy not installed"; \
		elif reason="$$(sudo automata-is-busy)"; then echo "busy: $$reason"; \
		else echo idle; fi; \
		echo "== timer"; systemctl --no-pager status automata-auto-upgrade.timer; \
		echo "== recent upgrades"; journalctl --no-pager -n 20 -u automata-auto-upgrade.service'

rollback: ## Roll TARGET back to its previous generation and print the result
	@ssh $(TARGET) ' \
		sudo nixos-rebuild switch --rollback && \
		printf "generation: " && readlink /nix/var/nix/profiles/system && \
		printf "revision: " && cat /etc/automata-flake-rev && echo'

clean: ## Remove local build symlinks and image artifacts
	rm -rf result result-* build
