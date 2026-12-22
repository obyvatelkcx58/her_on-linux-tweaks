# Runs and installs the scripts from this repo. Run "make" to see what it can do.
SHELL   := /bin/bash
BINDIR  ?= /usr/local/bin
OLDBIN  := $(HOME)/.local/bin
WPCONF  ?= $(or $(XDG_CONFIG_HOME),$(HOME)/.config)/wireplumber

REPO    := $(patsubst %/,%,$(dir $(abspath $(lastword $(MAKEFILE_LIST)))))
SCRIPTS := $(REPO)/audio/audioctl
SBC     := 51-disable-sbc-xq

# The commands that "make install" adds. Each is a link to audioctl, which looks at the name
# it was called by: audio-use-NAME is "audioctl NAME", the short names are listed in audioctl.
# They are files in PATH and not shell aliases, so bash, zsh and everything else finds them.
COMMANDS := audioctl audio-switch audio-mic audio-use-charge audio-use-blomprakt aus aum auc aub

# $(call unlink,DIR): remove the links in DIR that point into this repo, with sudo if DIR needs it
unlink = S=; [ -w "$(1)" ] || S=sudo; for t in "$(1)"/*; do \
  if [ -L "$$t" ]; then case "$$(readlink "$$t")" in "$(REPO)"/*) $$S rm "$$t" && echo "removed $$t" ;; esac; fi; \
  done

.DEFAULT_GOAL := help
.PHONY: help audio audio-switch audio-mic audio-list audio-doctor install uninstall check sbc-xq-off sbc-xq-on

help: ## show this list
	@awk -F':.*## ' '/^[a-z%-]+:.*## / { sub(/%/, "NAME", $$1); printf "  make %-12s %s\n", $$1, $$2 }' $(firstword $(MAKEFILE_LIST))

# audio: "make audio-X" is "audioctl X", straight from this directory, no install needed.
# "audio" has to be in .PHONY, or make takes the audio/ directory for the target.
AUDIOCTL := $(REPO)/audio/audioctl

audio: ## no sound? run this: finds the speaker and repairs it
	@"$(AUDIOCTL)"

audio-switch: ## go to the next Bluetooth speaker that answers, again for the one after it
	@"$(AUDIOCTL)" switch

audio-mic: ## nobody hears you? run this: unmutes the microphone and repairs it
	@"$(AUDIOCTL)" mic

audio-%: ## play on another speaker: make audio-charge, make audio-blomprakt VOL=30
	@"$(AUDIOCTL)" "$*" $(VOL)

audio-list: ## speakers and microphones with their volumes
	@"$(AUDIOCTL)" list

audio-doctor: ## look for reasons for silence or noise, change nothing
	@"$(AUDIOCTL)" doctor

install: ## commands for the whole system: audioctl, audio-switch (aus), audio-mic (aum), audio-use-charge (auc), audio-use-blomprakt (aub)
	@S=; mkdir -p "$(BINDIR)" 2>/dev/null; [ -w "$(BINDIR)" ] || S=sudo; \
	[ -d "$(BINDIR)" ] || $$S mkdir -p "$(BINDIR)" || exit 1; \
	me=$$(readlink -f "$(AUDIOCTL)"); \
	for n in $(COMMANDS); do \
	  t="$(BINDIR)/$$n"; other=$$(type -P "$$n"); \
	  if { [ -e "$$t" ] || [ -L "$$t" ]; } && [ "$$(readlink -f "$$t")" != "$$me" ]; then \
	    echo "skipped $$n: $$t is something else" >&2; \
	  elif [ -n "$$other" ] && [ "$$(readlink -f "$$other")" != "$$me" ]; then \
	    echo "skipped $$n: the system already has $$other" >&2; \
	  else \
	    $$S ln -sfn "$(AUDIOCTL)" "$$t" || exit 1; echo "$$t"; \
	  fi; \
	done
	@[ "$(BINDIR)" = "$(OLDBIN)" ] || { $(call unlink,$(OLDBIN)); }
	@case ":$$PATH:" in *":$(BINDIR):"*) ;; *) echo "note: $(BINDIR) is not in PATH" ;; esac

uninstall: ## remove those commands
	@$(call unlink,$(BINDIR)); $(call unlink,$(OLDBIN))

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
