# Local settings of the kplan wrapper, if any; public defaults otherwise.
KPLAN_SETTINGS ?= $(firstword $(wildcard ../kplan-settings.mk ../../kplan-settings.mk))
-include $(patsubst %kplan-settings.mk,%kplan-local.mk,$(KPLAN_SETTINGS)) $(KPLAN_SETTINGS)
# OCI base `make push` pushes to, e.g. a private registry for tests; official releases are
# published by the repository's workflow
CUSTOM_OCI ?=

MODULE = engine
BUILDDIR = build

KCL_FILES = $(wildcard *.k)

all:
	@echo "Make targets"
	@echo "  build          Build the module (version: $$(../bin/version-tick.sh get))"
	@echo "  push           Push the module to the registry ($(or $(CUSTOM_OCI),<CUSTOM_OCI>)/${MODULE})"
	@echo "  version        Advance version by 1 tick"
	@echo "  release        Release new version (commit, tag, push); then make build push"

.PHONY: build
build: kcl.mod
	rm -rf ${BUILDDIR}
	mkdir -p ${BUILDDIR}
	@../bin/version-tick.sh set kcl.mod "$$(../bin/version-tick.sh get)"
	cp kcl.mod ${BUILDDIR}/kcl.mod
	touch ${BUILDDIR}/kcl.mod.lock
	cp ${KCL_FILES} ${BUILDDIR}/
	cp kplan.yaml ${BUILDDIR}/kplan.yaml
	@echo "Built version: $$(../bin/version-tick.sh get build/kcl.mod)"

.PHONY: push
push:
ifeq ($(CUSTOM_OCI),)
	@echo "CUSTOM_OCI is not set: not pushed; the repository's workflow publishes tagged versions"
	@echo "to the official registry. For a test push: make push CUSTOM_OCI=<registry>"
else
	(cd ${BUILDDIR} && kcl mod push oci://$(CUSTOM_OCI)/${MODULE})
	@echo "Pushed version: $$(../bin/version-tick.sh get build/kcl.mod)"
endif

.PHONY: version
version:
	@../bin/version-tick.sh tick kplan.yaml
	@echo "New version: $$(../bin/version-tick.sh get)"

.PHONY: release
release:
	@../bin/version-tick.sh set kcl.mod "$$(../bin/version-tick.sh get)"
	@git add kcl.mod kplan.yaml
	git commit -m "New version: $$(../bin/version-tick.sh get)"
	git tag -a -m $$(../bin/version-tick.sh get) $$(../bin/version-tick.sh get)
	git push --follow-tags
	@#echo "Tag pushed: the repository's workflow publishes the module. For a test push: make build push CUSTOM_OCI=..."
	make build
	make push
