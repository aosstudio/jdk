include locks/openjdk.mk
include locks/boot-jdk.mk
include locks/macos.mk
include locks/windows.mk

BOOT_JDK ?=
BUILD_JOBS ?= 4
HOST_OS := $(shell uname -s)
JDK_OS ?= $(if $(filter Darwin,$(HOST_OS)),macos,$(if $(filter MSYS% MINGW%,$(HOST_OS)),windows,linux))
ifeq ($(JDK_OS),windows)
# An emulated MSYS2 process can report AMD64 even on ARM64 Windows.
JDK_ARCH ?= $(if $(or $(findstring -ARM64,$(HOST_OS)),$(filter ARM64,$(PROCESSOR_ARCHITECTURE) $(PROCESSOR_ARCHITEW6432))),aarch64,x86_64)
else
JDK_ARCH ?= $(subst arm64,aarch64,$(shell uname -m))
endif
JDK_LIBC ?= gnu

ifneq ($(JDK_ARCH),x86_64)
ifneq ($(JDK_ARCH),aarch64)
$(error Set JDK_ARCH to x86_64 or aarch64)
endif
endif

ifneq ($(filter macos windows,$(JDK_OS)),)
HOST_TRIPLET := $(JDK_ARCH)-$(JDK_OS)
else ifeq ($(JDK_OS),linux)
ifneq ($(JDK_LIBC),gnu)
ifneq ($(JDK_LIBC),musl)
$(error Set JDK_LIBC to gnu or musl)
endif
endif
HOST_TRIPLET := $(JDK_ARCH)-linux-$(JDK_LIBC)
else
$(error Set JDK_OS to linux, macos or windows)
endif

JDK_VERSION := $(subst +,-,$(patsubst jdk-%,%,$(OPENJDK_TAG)))
# Both macOS builds run on Apple Silicon.
BOOT_HOST := $(if $(filter macos,$(JDK_OS)),aarch64-macos,$(HOST_TRIPLET))
BOOT_ASSET := aosstudio-jdk-$(subst +,-,$(BOOT_VERSION))-$(BOOT_HOST).tar.gz
BOOT_URL := https://github.com/aosstudio/jdk/releases/download/v$(subst +,%2B,$(BOOT_VERSION))-$(BOOT_REVISION)/$(BOOT_ASSET)
BOOT_SHA256 := $(BOOT_SHA256_$(BOOT_HOST))

JDK_ASSET := aosstudio-jdk-$(JDK_VERSION)-$(HOST_TRIPLET)
SOURCE_ARCHIVE := aosstudio-jdk-$(JDK_VERSION)-sources.tar.gz
BASELINE_CHECK := build-common/scripts/check-x86-64-baseline.sh

export OPENJDK_TAG OPENJDK_COMMIT OPENJDK_SOURCE_EPOCH OPENJDK_SOURCE_URL OPENJDK_SHA256
export BOOT_URL BOOT_SHA256
export JDK_ARCH JDK_LIBC HOST_TRIPLET JDK_ASSET SOURCE_ARCHIVE

.PHONY: check build check-host verify package-name

check:
	shellcheck scripts/*.sh build-common/scripts/*.sh
	@printf '%s\n' "$$OPENJDK_COMMIT" | grep -Eq '^[0-9a-f]{40}$$'
	@printf '%s\n' "$$OPENJDK_SOURCE_EPOCH" | grep -Eq '^[1-9][0-9]*$$'
	@printf '%s\n' "$$OPENJDK_SHA256" | grep -Eq '^[0-9a-f]{64}$$'

ifneq ($(filter macos windows,$(JDK_OS)),)
build:
	bash scripts/build-$(JDK_OS).sh "$(BOOT_JDK)" "$(BUILD_JOBS)"

check-host:
	bash scripts/build-$(JDK_OS).sh --check-host

verify:
	bash scripts/verify-$(JDK_OS).sh
else
build:
	bash scripts/build-linux.sh "$(BOOT_JDK)" "$(BUILD_JOBS)"

check-host:
ifeq ($(JDK_LIBC),musl)
	@test -x /lib/ld-musl-$(JDK_ARCH).so.1
endif
ifeq ($(JDK_ARCH),x86_64)
	bash "$(BASELINE_CHECK)" $(if $(filter gnu,$(JDK_LIBC)),--require-note) "$$(gcc -print-file-name=Scrt1.o)"
else
	LC_ALL=C readelf --file-header "$$(gcc -print-file-name=Scrt1.o)" | grep -Eq 'Machine:[[:space:]]+AArch64$$'
endif

verify:
	bash scripts/verify-linux.sh "$(BASELINE_CHECK)"
endif

ifeq ($(JDK_OS),windows)
.PHONY: verify-bootstrap
verify-bootstrap:
ifeq (jdk-$(BOOT_VERSION),$(OPENJDK_TAG))
	printf '%s  %s\n' "$$BOOT_SHA256" "out/dist/$(JDK_ASSET).tar.gz" | sha256sum --check
endif
endif

package-name:
	@printf '%s.tar.gz\n' '$(JDK_ASSET)'

.PHONY: nightly-metadata release-metadata
nightly-metadata release-metadata:
	bash scripts/release-metadata.sh "$@" "$(JDK_VERSION)"
