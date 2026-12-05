MAKEFILE_DIR := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))

# Directories
DIST_DIR := $(MAKEFILE_DIR)dist

# Clone of the SlackBuilds.org repository fork, holding the SlackBuilds: relative
# to this Makefile or absolute. Override if the clone lives elsewhere.
FORK_OFFICIAL_SLACKBUILDS_PATH ?= ../slackbuilds_fork
FORK_DIR := $(abspath $(if $(filter /%,$(FORK_OFFICIAL_SLACKBUILDS_PATH)),,$(MAKEFILE_DIR))$(FORK_OFFICIAL_SLACKBUILDS_PATH))

# Required by most targets: <category>/<name> inside the fork, e.g. development/age
PKG ?=
PKG_DIR := $(patsubst %/,%,$(PKG))
PRGNAM := $(notdir $(PKG_DIR))

# Work areas under dist/, relative to /mnt inside the containers. Downloads are
# cached apart from the fork, and the SlackBuild runs from a fresh copy of the
# package directory, so nothing is ever written into the fork.
DOWNLOADS_DIR := dist/downloads/$(PRGNAM)
STAGE_DIR := dist/stage/$(PRGNAM)

# Packages in the fork whose .info names this maintainer email, as
# <category>/<name>: the set package_all and lint_all run over. Recursively
# expanded, so the fork is only scanned when a target needs the list.
MAINTAINER_EMAIL ?= ccarcaci@libero.it
PACKAGES = $(sort $(patsubst $(FORK_DIR)/%/,%,$(dir $(shell grep --files-with-matches --fixed-strings 'EMAIL="$(MAINTAINER_EMAIL)"' $(FORK_DIR)/*/*/*.info 2>/dev/null))))

# Recipes run inside Slackware 15.0 containers with this repo mounted on /mnt and
# the fork mounted read-only on /fork, so paths inside the quoted scripts below are
# relative to /mnt. Every package is x86_64-only, hence the pinned platform
# (emulated on arm64 hosts).
SLACKWARE_IMAGE ?= aclemons/slackware:15.0
SBO_TOOLS_IMAGE ?= aclemons/sbo-maintainer-tools:latest
DOCKER_RUN := docker run --rm --platform linux/amd64 --volume "$(MAKEFILE_DIR):/mnt" --volume "$(FORK_DIR):/fork:ro" --workdir /mnt

# The slackware image ships without ca-certificates, so wget cannot verify https:
# lend it the host's CA bundle (macOS, Debian, Fedora paths). Override if elsewhere.
CA_BUNDLE ?= $(firstword $(wildcard /etc/ssl/cert.pem /etc/ssl/certs/ca-certificates.crt /etc/pki/tls/certs/ca-bundle.crt))

##@ slackbuilds_toolbox - tooling for SlackBuilds kept in a SlackBuilds.org fork (Slackware 15.0)
##@ usage: make [target] PKG=<category>/<name>  (e.g. PKG=development/age)

.DEFAULT_GOAL := help

.PHONY: help
help: ## show this help message
	@awk 'BEGIN {FS = ":.*##"; printf ""} /^[a-zA-Z_-]+:.*?##/ { printf "  \033[36m%-20s\033[0m %s\n", $$1, $$2 } /^##@/ { printf "\n\033[1m%s\033[0m\n", substr($$0, 5) } ' $(MAKEFILE_LIST)

.PHONY: packages
packages: _check_fork ## list the fork packages maintained by MAINTAINER_EMAIL
	@for p in $(PACKAGES); do echo "$$p"; done

##@ submission

.PHONY: _check_fork
_check_fork:
	@[ -d "$(FORK_DIR)/.git" ] || { echo "error: no git clone at $(FORK_DIR), set FORK_OFFICIAL_SLACKBUILDS_PATH (see README.md)"; exit 1; }

.PHONY: _check_pkg
_check_pkg: _check_fork
	@[ -n "$(PKG_DIR)" ] || { echo "error: PKG is required  (e.g. make package PKG=development/age; yours: $(PACKAGES))"; exit 1; }
	@[ -f "$(FORK_DIR)/$(PKG_DIR)/$(PRGNAM).SlackBuild" ] || { echo "error: $(PKG_DIR)/$(PRGNAM).SlackBuild not found in $(FORK_DIR)  (yours: $(PACKAGES))"; exit 1; }

# Fetches what <PKG>.info lists in DOWNLOAD / DOWNLOAD_x86_64 (the two fields these
# packages use) into dist/downloads/<name>/ and checks each file against the
# matching MD5SUM / MD5SUM_x86_64 entry, paired by position. Files already present
# are not fetched again, only checked. A mismatch keeps the file for inspection:
# delete it to fetch it again.
.PHONY: download
download: _check_pkg ## download the files listed in <PKG>.info and check their MD5SUM. PKG=<category>/<name>
	@[ -n "$(CA_BUNDLE)" ] || { echo "error: no host CA bundle found, set CA_BUNDLE=<path to PEM bundle>"; exit 1; }
	@$(DOCKER_RUN) --volume "$(CA_BUNDLE):/etc/ssl/cert.pem:ro" $(SLACKWARE_IMAGE) bash -c ' \
		. /fork/$(PKG_DIR)/$(PRGNAM).info && \
		mkdir --parents $(DOWNLOADS_DIR) && cd $(DOWNLOADS_DIR) && \
		for field in "$$DOWNLOAD|$$MD5SUM" "$$DOWNLOAD_x86_64|$$MD5SUM_x86_64"; do \
			urls=$${field%%|*}; sums=$${field##*|}; \
			[ -n "$$urls" ] && [ "$$urls" != UNSUPPORTED ] || continue; \
			set -- $$sums; \
			for url in $$urls; do \
				file=$${url##*/}; want=$$1; shift; \
				[ -f "$$file" ] || { wget --quiet --output-document="$$file.part" "$$url" && mv "$$file.part" "$$file"; } \
					|| { rm --force "$$file.part"; echo "error: could not download $$url"; exit 1; }; \
				have=$$(md5sum "$$file" | cut --delimiter=" " --fields=1); \
				[ "$$have" = "$$want" ] \
					|| { echo "error: MD5SUM mismatch for $(DOWNLOADS_DIR)/$$file (expected $$want, got $$have)"; exit 1; }; \
				echo "$$file: MD5SUM ok"; \
			done; \
		done'

# Rebuilds dist/stage/<name>/ from scratch: the fork's package directory as it is
# in the working tree, plus the checked downloads, where the SlackBuild reads them
# ($CWD). Starting fresh keeps files deleted from the fork out of the build.
.PHONY: _stage
_stage: download
	@$(DOCKER_RUN) $(SLACKWARE_IMAGE) bash -c ' \
		set -o errexit; \
		rm --recursive --force $(STAGE_DIR); \
		mkdir --parents $(dir $(STAGE_DIR)); \
		cp --recursive /fork/$(PKG_DIR) $(STAGE_DIR); \
		cp $(DOWNLOADS_DIR)/* $(STAGE_DIR)/ 2>/dev/null || true'

# slackbuilds.org accepts tar, tar.gz, tar.bz2 or tar.xz holding a directory named
# after the package with $PRGNAM.SlackBuild, $PRGNAM.info, slack-desc and README,
# and rejects uploads that include source code. The archive is the fork's package
# directory as it is in the working tree; anything .info tells the downloader to
# fetch is excluded in case it was left there by hand.
# Only DOWNLOAD and DOWNLOAD_x86_64 are read, the two fields these packages use.
.PHONY: package
package: download ## check the .info downloads, then build dist/<name>.tar.gz from the fork for submission. PKG=<category>/<name>
	@$(DOCKER_RUN) $(SLACKWARE_IMAGE) bash -c ' \
		for f in $(PRGNAM).SlackBuild $(PRGNAM).info slack-desc README; do \
			[ -f "/fork/$(PKG_DIR)/$$f" ] || { echo "error: $(PKG_DIR)/$$f is required by the submission guidelines"; exit 1; }; \
		done; \
		mkdir --parents dist && \
		excludes=$$( . /fork/$(PKG_DIR)/$(PRGNAM).info; \
			for u in $$DOWNLOAD $$DOWNLOAD_x86_64; do \
				[ "$$u" = UNSUPPORTED ] || echo "--exclude=$(PRGNAM)/$${u##*/}"; \
			done ) && \
		tar $$excludes --owner=root --group=root --directory=/fork/$(dir $(PKG_DIR)) --create --gzip --file=dist/$(PRGNAM).tar.gz $(PRGNAM) && \
		echo "created dist/$(PRGNAM).tar.gz:" && \
		tar --list --gzip --file=dist/$(PRGNAM).tar.gz | sed "s/^/  /"'

.PHONY: package_all
package_all: _check_fork ## build dist/<name>.tar.gz for every package maintained by MAINTAINER_EMAIL
	@for p in $(PACKAGES); do \
		$(MAKE) --no-print-directory package PKG=$$p || exit 1; \
	done

##@ lint

# Runs the staged SlackBuild into dist/ in the sbo-maintainer-tools image rather
# than the slackware one: same Slackware 15.0, but it carries binutils, and without
# strip the binaries ship unstripped.
.PHONY: build
build: _stage ## run <name>.SlackBuild, writing the Slackware package to dist/. PKG=<category>/<name>
	@$(DOCKER_RUN) $(SBO_TOOLS_IMAGE) bash -c 'OUTPUT=/mnt/dist bash $(STAGE_DIR)/$(PRGNAM).SlackBuild'

# sbolint checks the submission tarball, exactly what gets uploaded; sbopkglint
# installs the built package into a scratch root and checks its contents.
.PHONY: lint
lint: package build ## run sbolint on dist/<name>.tar.gz and sbopkglint on the built package. PKG=<category>/<name>
	@$(DOCKER_RUN) $(SBO_TOOLS_IMAGE) bash -c ' \
		sbolint dist/$(PRGNAM).tar.gz; lint=$$?; \
		sbopkglint dist/$$(PRINT_PACKAGE_NAME=1 bash $(STAGE_DIR)/$(PRGNAM).SlackBuild) && exit $$lint'

# Smoke test in a throwaway slackware container: build, installpkg, then run RUN.
# This image has no strip, so the binaries stay unstripped: fine for a smoke test,
# use `make lint` to check the package as SBo would build it.
RUN ?= $(PRGNAM) --version

.PHONY: try
try: _stage ## build, install and run <name> in a fresh slackware container. PKG=<category>/<name> [RUN="<command>"]
	@$(DOCKER_RUN) $(SLACKWARE_IMAGE) bash -c ' \
		set -o errexit; \
		OUTPUT=/tmp bash $(STAGE_DIR)/$(PRGNAM).SlackBuild; \
		installpkg /tmp/$$(PRINT_PACKAGE_NAME=1 bash $(STAGE_DIR)/$(PRGNAM).SlackBuild); \
		echo "+ $(RUN)"; \
		$(RUN)'

.PHONY: lint_all
lint_all: _check_fork ## run lint for every package maintained by MAINTAINER_EMAIL
	@for p in $(PACKAGES); do \
		$(MAKE) --no-print-directory lint PKG=$$p || exit 1; \
	done

##@ cleanup

# Everything the targets write lives under dist/ (tarballs, built packages, the
# download cache and the staged copies); the fork is mounted read-only.
.PHONY: clean
clean: ## remove dist/, including the download cache
	@rm -rfv $(DIST_DIR)
	@echo "clean complete!"
