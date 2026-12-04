include locks/openjdk.mk
include locks/build-common.mk

BOOT_JDK ?=
BUILD_JOBS ?= 4
JDK_LIBC ?= gnu

ifneq ($(JDK_LIBC),gnu)
ifneq ($(JDK_LIBC),musl)
$(error Set JDK_LIBC to gnu or musl)
endif
endif

JDK_VERSION := $(subst +,-,$(patsubst jdk-%,%,$(OPENJDK_TAG)))
BOOT_JDK_VERSION ?= $(JDK_VERSION)
HOST_TRIPLET := x86_64-linux-$(JDK_LIBC)
JDK_ASSET := aosstudio-jdk-$(JDK_VERSION)-$(HOST_TRIPLET)
SOURCE_ARCHIVE := aosstudio-jdk-$(JDK_VERSION)-sources.tar.gz
BASELINE_CHECK := out/build-common/$(BUILD_COMMON_COMMIT)/check-x86-64-baseline.sh

export OPENJDK_TAG OPENJDK_COMMIT OPENJDK_SOURCE_EPOCH OPENJDK_SOURCE_URL OPENJDK_SHA256
export BOOT_JDK_VERSION JDK_LIBC HOST_TRIPLET JDK_ASSET SOURCE_ARCHIVE

.PHONY: check build check-host verify fetch-baseline-check package-name

check:
	shellcheck scripts/build-linux.sh scripts/verify-linux.sh
	@printf '%s\n' "$$OPENJDK_COMMIT" | grep -Eq '^[0-9a-f]{40}$$'
	@printf '%s\n' "$$OPENJDK_SOURCE_EPOCH" | grep -Eq '^[1-9][0-9]*$$'
	@printf '%s\n' "$$OPENJDK_SHA256" | grep -Eq '^[0-9a-f]{64}$$'
	@printf '%s\n' '$(BUILD_COMMON_COMMIT)' | grep -Eq '^[0-9a-f]{40}$$'
	@printf '%s\n' '$(BASELINE_CHECK_SHA256)' | grep -Eq '^[0-9a-f]{64}$$'

build:
	bash scripts/build-linux.sh "$(BOOT_JDK)" "$(BUILD_JOBS)"

check-host: fetch-baseline-check
ifeq ($(JDK_LIBC),gnu)
	bash "$(BASELINE_CHECK)" --require-note "$$(gcc -print-file-name=Scrt1.o)"
else
	@test -x /lib/ld-musl-x86_64.so.1
	bash "$(BASELINE_CHECK)" "$$(gcc -print-file-name=Scrt1.o)"
endif

verify: fetch-baseline-check
	bash scripts/verify-linux.sh "$(BASELINE_CHECK)"

package-name:
	@printf '%s.tar.gz\n' '$(JDK_ASSET)'

fetch-baseline-check:
	@set -eu; \
	checker='$(BASELINE_CHECK)'; \
	if [ -f "$$checker" ] && [ "$$(sha256sum < "$$checker")" = '$(BASELINE_CHECK_SHA256)  -' ]; then exit 0; fi; \
	mkdir -p "$${checker%/*}"; \
	tmp=$$(mktemp "$$checker.XXXXXXXX"); \
	trap 'rm -f -- "$$tmp"' EXIT; \
	curl --disable --fail --silent --show-error --location --retry 3 \
	    --proto '=https' --proto-redir '=https' --connect-timeout 30 --max-time 120 \
	    --output "$$tmp" 'https://raw.githubusercontent.com/aosstudio/build-common/$(BUILD_COMMON_COMMIT)/scripts/check-x86-64-baseline.sh'; \
	printf '%s  %s\n' '$(BASELINE_CHECK_SHA256)' "$$tmp" | sha256sum --check; \
	mv -T -- "$$tmp" "$$checker"
