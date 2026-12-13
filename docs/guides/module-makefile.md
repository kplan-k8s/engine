# Makefile for module repositories

Custom modules (platforms, handlers, engines) live in their owners' repositories and are
published as OCI modules. The template below gives such a repository the targets the
[kplan wrapper](https://github.com/kplan-k8s/kplan) expects of every sub-repository, so
`make check`, `make build` and `make push` in the wrapper cover it too:

| Target | What it does |
|--------|--------------|
| `make check` | `kcl lint` and, where there are `*_test.k` files, `kcl test` of what is published; fails if the schema dependency in `kcl.mod` differs from the schema version in `kplan.yaml` |
| `make build` | copies what is published to `build/`: `kcl.mod`, `kplan.yaml`, `*.k` and the directories at the top, except `apps/` (test instances) and directories holding a file `DO_NOT_PUBLISH` |
| `make push` | `kcl mod push` of `build/` to `oci://$(CUSTOM_OCI)/<module name>` |
| `make version` | raises the version in `kplan.yaml` by one tick, `0.1.0` to `0.1.1` (`V=0.2.0`: sets it) |
| `make release` | sets the version of `kcl.mod` to the one of `kplan.yaml`, commits both, tags the commit with the version and pushes both; `make build push` then publishes it |

Copy it as `Makefile` into the repository root, next to `kcl.mod`. The module's name comes
from `kcl.mod`, its version from `kplan.yaml`: `make version` and `make release` set the version
of `kcl.mod` to it, and a schema dependency with a `tag` in `kcl.mod` to the first schema version in
`kplan.yaml` (a handler's, or a platform's first toolchain's). The [platform](https://github.com/kplan-k8s/platform-template) repository comes
with it, extended to render its test instances.

Packages have a Makefile of their own: a library holds many packages, each versioned and
published on its own, see the [package library template](https://github.com/kplan-k8s/package-template).

kplan writes the `kcl.mod` it renders with, so the dependencies in the repository's `kcl.mod` are
only for `make check` and editors. Name released versions there, e.g. `schema = { oci =
"oci://ghcr.io/kplan-k8s/schema", tag = "0.1.18" }` and the engine likewise: the module is then
checked against what platforms run, the same locally and in CI. `make version` keeps the schema's
tag at the version in `kplan.yaml`; the engine's is your choice.

## Settings

`CUSTOM_OCI` is the registry `make push` publishes the module to; it has no default. In a
repository of its own, fill in the `CUSTOM_OCI ?=` line of the Makefile
(`CUSTOM_OCI ?= registry.example.com/kplan`). Inside the kplan wrapper, the wrapper's
`kplan-settings.mk` and `kplan-local.mk` take precedence, so no registry needs to be written into
the repository. As every setting is assigned with `?=`, the command line and the environment
override all of them: `make push CUSTOM_OCI=registry.example.com/kplan`.

`make push` pushes with `kcl mod push`, which needs the registry's credentials: log in once with
`kcl registry login <registry host>`. A private registry works as any other, e.g. Harbor
(`CUSTOM_OCI ?= harbor.example.com/kplan`) or the package registry of a Gitea instance
(`CUSTOM_OCI ?= gitea.example.com/<owner>`).

Where a module is rendered from is not a setting: those sources are in the `kplan.yaml` of the
application spec and the platform. Git remotes are in `.git/config`.

The other variables can be overridden the same way, or set before the include in the Makefile:
`FILES` (published files and directories), `BUILDDIR`, `KCL`.

## Holding back a directory

A directory with a file named `DO_NOT_PUBLISH` stays in the repository but is not published, nor
linted or tested by `make check`, e.g. settings that are not adapted to a new schema version yet.
The first line of the file says why; `make check` and `make build` print it:

```text
not published: staging: not yet adapted to schema 0.2 (DO_NOT_PUBLISH)
```

Remove the file to publish the directory again.

## Template

<!-- snippet: docs/templates/Makefile.module -->
```make
# Makefile for a custom KPlan module repository: a platform, handler or engine.
# SPDX-License-Identifier: MIT-0 (copy and change it freely, no notice needed)
# From the KPlan engine's docs/templates/Makefile.module (see docs/guides/module-makefile.md).
# Targets of the kplan wrapper: check, build, push.

# Local settings of the kplan wrapper, if any; public defaults otherwise.
KPLAN_SETTINGS ?= $(firstword $(wildcard ../kplan-settings.mk ../../kplan-settings.mk))
-include $(patsubst %kplan-settings.mk,%kplan-local.mk,$(KPLAN_SETTINGS)) $(KPLAN_SETTINGS)
# OCI base `make push` publishes this module to: $(CUSTOM_OCI)/$(MODULE). Outside the wrapper,
# set it here, e.g. CUSTOM_OCI ?= registry.example.com/kplan (Harbor: <host>/<project>, Gitea's package
# registry: <host>/<owner>)
CUSTOM_OCI ?=

KCL      ?= kcl
BUILDDIR ?= build
# name of the module, from kcl.mod; its version, from kplan.yaml (make version and make release
# set kcl.mod's to it)
MODULE   ?= $(shell sed -n 's/^name *= *"\(.*\)"/\1/p' kcl.mod)
VERSION  ?= $(shell sed -n 's/^version: *//p' kplan.yaml)
# Directories published with the module: all at the top, except apps/ (the test instances),
# build/ and those holding a file DO_NOT_PUBLISH, e.g. settings not yet adapted to the schema
# version; its first line says why.
DIRS     := $(filter-out apps build,$(patsubst %/,%,$(wildcard */)))
HELD     := $(foreach d,$(DIRS),$(if $(wildcard $(d)/DO_NOT_PUBLISH),$(d)))
PUBDIRS  := $(filter-out $(HELD),$(DIRS))
# files and directories published with the module
FILES    ?= kcl.mod $(wildcard kplan.yaml *.k) $(PUBDIRS)

.PHONY: help check held build push clean version release

help:
	@echo "  check   lint the module and run its tests (*_test.k)"
	@echo "  build   copy the files to publish to $(BUILDDIR)/ (not apps/, nor directories with DO_NOT_PUBLISH)"
	@echo "  push    push $(BUILDDIR)/ to oci://$(or $(CUSTOM_OCI),<CUSTOM_OCI>)/$(MODULE) (version $(VERSION))"
	@echo "  version raise the version in kplan.yaml by one tick (V=x.y.z: set it)"
	@echo "  release set kcl.mod to the version of kplan.yaml, commit, tag the commit and push; then make build push"

# Lints and tests what is published; held back directories are left out.
check: held
	@$(SCHEMA_CHECK)
	$(KCL) lint .
	@for d in $(PUBDIRS); do echo "$(KCL) lint $$d"; $(KCL) lint "$$d" || exit 1; done
	@if ls *_test.k >/dev/null 2>&1; then echo "$(KCL) test ."; $(KCL) test .; fi
	@for d in $(PUBDIRS); do \
		if [ -n "$$(find "$$d" -name '*_test.k' | head -n 1)" ]; then echo "$(KCL) test ./$$d/..."; $(KCL) test "./$$d/..." || exit 1; fi; \
	done

held:
	@for d in $(HELD); do \
		reason=$$(head -n 1 "$$d/DO_NOT_PUBLISH"); echo "not published: $$d$${reason:+: $$reason} (DO_NOT_PUBLISH)"; \
	done

# The published kcl.mod keeps its dependencies as they are: kplan writes the kcl.mod files
# of the modules it renders with, from the kplan.yaml files.
build: held
	rm -rf $(BUILDDIR)
	mkdir -p $(BUILDDIR)
	cp -R $(FILES) $(BUILDDIR)/
	touch $(BUILDDIR)/kcl.mod.lock
	@echo "Built $(MODULE) $(VERSION)"

# Pushes with kcl mod push: log in to the registry first, `kcl registry login <registry host>`.
push:
	@test -f $(BUILDDIR)/kcl.mod || { echo "nothing to push: run 'make build' first"; exit 1; }
	@test -n '$(CUSTOM_OCI)' || { echo "CUSTOM_OCI is not set: where to push $(MODULE)"; exit 1; }
	cd $(BUILDDIR) && $(KCL) mod push oci://$(CUSTOM_OCI)/$(MODULE)
	@echo "Pushed $(MODULE) $(VERSION) to oci://$(CUSTOM_OCI)/$(MODULE)"

clean:
	rm -rf $(BUILDDIR)

# kplan.yaml has the version; kcl.mod, published with it, gets the same.
SET_KCL_MOD_VERSION = sed -i.bak "s/^version *=.*/version = \"$(1)\"/" kcl.mod && rm kcl.mod.bak

# kcl.mod's schema dependency (for kcl lint and editors; kplan writes its own) follows kplan.yaml:
# the first schema version there, a handler's or a platform's first toolchain's. A dependency
# without a tag, e.g. a path, is left alone.
SCHEMA_SED = -e 's/^ *schema: *{ *version: *\([^ ,}]*\).*/\1/p' -e '/^ *schema: *$$/,/version:/s/^ *version: *//p'
SYNC_KCL_MOD_SCHEMA = s=$$(sed -n $(SCHEMA_SED) kplan.yaml | head -n 1); \
	if [ -n "$$s" ] && grep -q '^schema *= *{.*tag *=' kcl.mod; then \
		sed -i.bak "s/^\(schema *= *{.*tag *= *\"\)[^\"]*\"/\1$$s\"/" kcl.mod && rm kcl.mod.bak; fi
SCHEMA_CHECK = s=$$(sed -n $(SCHEMA_SED) kplan.yaml | head -n 1); \
	m=$$(sed -n 's/^schema *= *{.*tag *= *"\([^"]*\)".*/\1/p' kcl.mod); \
	[ -z "$$m" ] || [ "$$m" = "$$s" ] || { echo "kcl.mod names schema $$m, kplan.yaml $$s: 'make version' sets it, or edit kcl.mod"; exit 1; }

version:
	@old='$(VERSION)'; new='$(V)'; new=$${new:-$${old%.*}.$$(($${old##*.} + 1))}; \
	sed -i.bak "s/^version:.*/version: $$new/" kplan.yaml && rm kplan.yaml.bak; \
	$(call SET_KCL_MOD_VERSION,$$new); \
	$(SYNC_KCL_MOD_SCHEMA); \
	echo "New version: $$new"

release:
	@test -z "$$(git tag -l '$(VERSION)')" || { echo "tag $(VERSION) exists: raise the version with 'make version' first"; exit 1; }
	@$(call SET_KCL_MOD_VERSION,$(VERSION))
	@$(SYNC_KCL_MOD_SCHEMA)
	git diff --quiet HEAD -- kplan.yaml kcl.mod || git commit -m "New version: $(VERSION)" -- kplan.yaml kcl.mod
	git tag -a -m $(VERSION) $(VERSION)
	git push --follow-tags
	@echo "Released $(MODULE) $(VERSION); publish it with: make build push"
```
