# ==================================================================================
# gh-release-key Makefile
# packager friendly, MIT license
# Run `make help` for usage
# ==================================================================================

# Safety rules
.POSIX:
.DELETE_ON_ERROR:

# System tools
SHELL			:= /bin/sh
.SHELLFLAGS		:= -ec
INSTALL			?= install
INSTALL_PROGRAM ?= $(INSTALL) -m 755
INSTALL_DATA	?= $(INSTALL) -m 644
INSTALL_DIR     ?= $(INSTALL) -d -m 755
FIND			?= find
SED				?= sed
RM				?= rm -f
SHFMT			?= shfmt
SHELLCHECK		?= shellcheck
BATS			?= bats
GIT				?= git

# Standard directory variables
DESTDIR			?=
prefix		    ?= /usr/local
exec_prefix     ?= $(prefix)
bindir		    ?= $(exec_prefix)/bin
datarootdir     ?= $(prefix)/share
datadir			?= $(datarootdir)


# Files
TARGET			:= gh-release-key
BUILD			:= build

# `make dist` archives this ref under this name (the release workflow passes the tag)
VERSION			:= $(shell cat VERSION 2>/dev/null)
DIST_REF		?= HEAD
DIST_NAME		?= $(TARGET)-$(VERSION)

# packaging/ isn't in release tarballs, so it's linted only where it's there
PACKAGING		:= packaging/render

# Verbosity
V				?= 0
ifeq ($(V), 1)
	Q :=
else
	Q := @
endif

.PHONY: all help build install uninstall installcheck check lint test test-unit dist clean FORCE

all: build ## Build the script (default target)

help: ## Show this help message
	@awk 'BEGIN {FS = ":.*##"} /^[a-zA-Z0-9_-]+:.*##/ { printf " %-12s %s\n", $$1, $$2 }' $(MAKEFILE_LIST) | sort
	@echo ""
	@echo "Current Configuration:"
	@echo " prefix      = $(prefix)"
	@echo " DESTDIR     = $(DESTDIR)"
	@echo " bindir      = $(bindir)"
	@echo ""
	@echo "Override with e.g. 'make install prefix=/usr' or 'make V=1 install'."

build: $(BUILD)/$(TARGET) ## Fill in the version

# Always rebuilt: what's baked in depends on VERSION, which make can't see changing
$(BUILD)/$(TARGET): $(TARGET) FORCE
	@printf ' %-8s %s\n' "SED" "$(TARGET) -> $@"
	$(Q)$(INSTALL_DIR) $(BUILD)
	$(Q)$(SED) -e "s|@VERSION@|$(VERSION)|g" $(TARGET) >$@
	$(Q)chmod +x $@


install: build ## Install the script (respects DESTDIR, prefix)
	@printf ' %-8s %s\n' "INSTALL" "$(DESTDIR)$(bindir)/$(TARGET)"
	$(Q)$(INSTALL_DIR) "$(DESTDIR)$(bindir)"
	$(Q)$(INSTALL_PROGRAM) $(BUILD)/$(TARGET) "$(DESTDIR)$(bindir)/$(TARGET)"
	@echo "Installation complete. Start with: gh-release-key help"

uninstall: ## Remove installed files
	@printf ' %-8s %s\n' "RM" "$(DESTDIR)$(bindir)/$(TARGET)"
	$(Q)$(RM) "$(DESTDIR)$(bindir)/$(TARGET)"
	@echo "Note: your settings were left in ~/.config/gh-release-key"
	@echo "Uninstallation complete."

# The temporary prefix has a space in it, to prove the quoting holds up.
installcheck: ## Install into a temporary prefix, run that copy, then check uninstall leaves nothing
	$(Q)tmp=$$(mktemp -d) && trap 'rm -rf "$$tmp"' EXIT && \
	p="$$tmp/install root" && \
	printf ' %-8s %s\n' "INSTALL" "$$p" && \
	$(MAKE) --no-print-directory install prefix="$$p" >/dev/null && \
	printf ' %-8s %s\n' "TEST" "$$p/bin/$(TARGET)" && \
	"$$p/bin/$(TARGET)" help | grep -q 'Usage:' && \
	have=$$("$$p/bin/$(TARGET)" version) && \
	if [ "$$have" != "$(TARGET) $(VERSION)" ]; then \
		echo "error: the installed copy says '$$have', not '$(TARGET) $(VERSION)'" >&2; exit 1; \
	fi && \
	printf ' %-8s %s\n' "UNINST" "$$p" && \
	$(MAKE) --no-print-directory uninstall prefix="$$p" >/dev/null && \
	left=$$($(FIND) "$$p" -type f -o -type l) && \
	if [ -n "$$left" ]; then \
		printf 'error: uninstall left these behind:\n%s\n' "$$left" >&2; exit 1; \
	fi

lint: ## Run shellcheck and shfmt over the script, tests and packaging
	@command -v $(SHELLCHECK) >/dev/null 2>&1 || { echo "error: shellcheck not found in PATH." >&2; exit 1; }
	@command -v $(SHFMT) >/dev/null 2>&1 || { echo "error: shfmt not found in PATH." >&2; exit 1; }
	@printf ' %-8s %s\n' "LINT" " Running shellcheck..."
	$(Q)$(SHELLCHECK) -s bash $(TARGET)
	$(Q)$(SHELLCHECK) -s bash test/*.bash test/mocks/*
	$(Q)$(SHELLCHECK) test/*.bats
	$(Q)if [ -f $(PACKAGING) ]; then $(SHELLCHECK) $(PACKAGING); fi
	@printf ' %-8s %s\n' "FMT" " Running shfmt..."
	$(Q)$(SHFMT) -l -d -i 4 $(TARGET) test/*.bash test/mocks/*
	$(Q)$(SHFMT) -l -d -i 4 -ln bats test/*.bats
	$(Q)if [ -f $(PACKAGING) ]; then $(SHFMT) -l -d -i 4 $(PACKAGING); fi

test-unit: ## Run the test suite (real gpg, mocked GitHub and keyserver; needs bats, jq, gpg)
	@for t in $(BATS) jq gpg gpg-agent; do \
		command -v $$t >/dev/null 2>&1 || { echo "error: $$t not found in PATH." >&2; exit 1; }; \
	done
	@printf ' %-8s %s\n' "TEST" "Running unit tests..."
	$(Q)$(BATS) --tap test/

test: test-unit ## Run the full test suite

check: lint test ## Run lint and test together

dist: ## Archive DIST_REF as DIST_NAME.tar.gz plus a sha256 file (the release workflow runs this)
	@printf ' %-8s %s\n' "ARCHIVE" "$(DIST_NAME).tar.gz"
	$(Q)$(GIT) archive --format=tar.gz --prefix="$(DIST_NAME)/" -o "$(DIST_NAME).tar.gz" "$(DIST_REF)"
	@printf ' %-8s %s\n' "SHA256" "$(DIST_NAME).tar.gz.sha256"
	$(Q)sha256sum "$(DIST_NAME).tar.gz" >"$(DIST_NAME).tar.gz.sha256"

clean: ## Remove build artifacts
	@printf ' %-8s %s\n' "RM" "$(BUILD)/ $(DIST_NAME).tar.gz $(DIST_NAME).tar.gz.sha256"
	$(Q)$(RM) -r $(BUILD)
	$(Q)$(RM) "$(DIST_NAME).tar.gz" "$(DIST_NAME).tar.gz.sha256"

FORCE:
