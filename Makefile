# Runs and installs the scripts from this repo. Run "make" to see what it can do.
SHELL   := /bin/bash
BINDIR  ?= $(HOME)/.local/bin
WPCONF  ?= $(or $(XDG_CONFIG_HOME),$(HOME)/.config)/wireplumber

REPO    := $(patsubst %/,%,$(dir $(abspath $(lastword $(MAKEFILE_LIST)))))
SCRIPTS := $(REPO)/audio/audioctl
SBC     := 51-disable-sbc-xq

.DEFAULT_GOAL := help
.PHONY: help audio audio-list audio-doctor install uninstall check sbc-xq-off sbc-xq-on

help: ## show this list
	@awk -F':.*## ' '/^[a-z%-]+:.*## / { sub(/%/, "NAME", $$1); printf "  make %-12s %s\n", $$1, $$2 }' $(firstword $(MAKEFILE_LIST))

# audio: "make audio-X" is "audioctl X", straight from this directory, no install needed.
# "audio" has to be in .PHONY, or make takes the audio/ directory for the target.
AUDIOCTL := $(REPO)/audio/audioctl

audio: ## no sound? run this: finds the speaker and repairs it
	@"$(AUDIOCTL)"

audio-%: ## play on another speaker: make audio-charge, make audio-blomprakt VOL=30
	@"$(AUDIOCTL)" "$*" $(VOL)

audio-list: ## speakers and microphones with their volumes
	@"$(AUDIOCTL)" list

audio-doctor: ## look for reasons for silence or noise, change nothing
	@"$(AUDIOCTL)" doctor

install: ## link the scripts into ~/.local/bin (or BINDIR=...)
	@mkdir -p "$(BINDIR)"
	@for s in $(SCRIPTS); do \
	  t="$(BINDIR)/$${s##*/}"; \
	  if [ -e "$$t" ] && [ ! -L "$$t" ]; then echo "$$t is not a link, leaving it alone" >&2; exit 1; fi; \
	  ln -sfn "$$s" "$$t" && echo "$$t -> $$s"; \
	done
	@case ":$$PATH:" in *":$(BINDIR):"*) ;; *) echo "note: $(BINDIR) is not in PATH" ;; esac

uninstall: ## remove those links
	@for s in $(SCRIPTS); do \
	  t="$(BINDIR)/$${s##*/}"; \
	  if [ "$$(readlink "$$t")" = "$$s" ]; then rm "$$t" && echo "removed $$t"; fi; \
	done

check: ## check the scripts (bash -n and shellcheck)
	@for s in $(SCRIPTS); do bash -n "$$s" || exit 1; done
	@if command -v shellcheck >/dev/null; then shellcheck $(SCRIPTS); else echo "shellcheck not installed, syntax check only"; fi
	@echo "scripts ok"

sbc-xq-off: ## turn off the SBC-XQ Bluetooth codec (speakers that buzz)
	@case "$$(wireplumber --version 2>/dev/null)" in \
	  *"libwireplumber 0.4"*) f=bluetooth.lua.d/$(SBC).lua ;; \
	  *"libwireplumber "*)    f=wireplumber.conf.d/$(SBC).conf ;; \
	  *) echo "WirePlumber not found" >&2; exit 1 ;; \
	esac; \
	install -Dm644 "$(REPO)/audio/wireplumber/$${f##*/}" "$(WPCONF)/$$f" && echo "installed $(WPCONF)/$$f"
	@echo "log out and back in to apply it"

sbc-xq-on: ## undo sbc-xq-off
	@rm -fv "$(WPCONF)/bluetooth.lua.d/$(SBC).lua" "$(WPCONF)/wireplumber.conf.d/$(SBC).conf"
	@echo "log out and back in to apply it"
