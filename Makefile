include locks/openjdk.mk

BOOT_JDK ?=
BUILD_JOBS ?= 4

JDK_VERSION := $(subst +,-,$(patsubst jdk-%,%,$(OPENJDK_TAG)))
BOOT_JDK_VERSION ?= $(JDK_VERSION)
JDK_ASSET := aosstudio-jdk-$(JDK_VERSION)-x86_64-linux-gnu
SOURCE_ARCHIVE := aosstudio-jdk-$(JDK_VERSION)-sources.tar.gz

export OPENJDK_TAG OPENJDK_COMMIT OPENJDK_SOURCE_EPOCH OPENJDK_SOURCE_URL OPENJDK_SHA256
export BOOT_JDK_VERSION JDK_ASSET SOURCE_ARCHIVE

.PHONY: check build verify

check:
	shellcheck scripts/build-linux.sh scripts/verify-linux.sh
	@printf '%s\n' "$$OPENJDK_COMMIT" | grep -Eq '^[0-9a-f]{40}$$'
	@printf '%s\n' "$$OPENJDK_SOURCE_EPOCH" | grep -Eq '^[1-9][0-9]*$$'
	@printf '%s\n' "$$OPENJDK_SHA256" | grep -Eq '^[0-9a-f]{64}$$'

build:
	bash scripts/build-linux.sh "$(BOOT_JDK)" "$(BUILD_JOBS)"

verify:
	bash scripts/verify-linux.sh
