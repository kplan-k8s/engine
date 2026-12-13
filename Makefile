# Developer entry points for the KPlan engine repository.
# The schema is a separate repository, checked out as schema/ or, in the kplan wrapper, next to
# this repository as ../schema, linked as schema/ (see docs/contributing/development.md).

KCL    ?= kcl
PYTHON ?= python3
# Unset ArgoCD variables so rendering is reproducible (they select instance name and namespace).
unexport ARGOCD_APP_NAME ARGOCD_APP_NAMESPACE

SCHEMA_VERSION = $(shell sed -n '/^  schema:/,/version:/s/^ *version: *//p' engine/kplan.yaml)

.PHONY: help check schema test golden golden-update validate lint docs-check manifests-check build push version release clean

help:
	@echo "  check          run all offline checks (test, golden, lint, docs-check)"
	@echo "  test           run the KCL test suite (RUN=<regex> to select tests)"
	@echo "  golden         compare rendered examples/apps/*/main.k with tests/golden/*.yaml"
	@echo "  golden-update  rewrite tests/golden/*.yaml after an intended change"
	@echo "  validate       validate rendered manifests with kubeconform (needs network)"
	@echo "  lint           kcl lint the engine module"
	@echo "  docs-check     check doc links and snippets"
	@echo "  manifests-check check kplan.yaml manifests against the KCL sources"
	@echo "  build          build the engine module in engine/build"
	@echo "  push           push engine/build to the registry (CUSTOM_OCI, see engine/Makefile)"
	@echo "  version        raise the engine's version by one tick"
	@echo "  release        commit the version, tag it, push, then build and push the module"

check: schema test golden lint docs-check manifests-check

# The engine, examples and tests use the schema checkout in schema/ (path dependencies).
# In the kplan wrapper the schema is a sibling checkout; schema/ links to it.
schema:
	@if [ ! -e schema ] && [ -f ../schema/kcl.mod ]; then ln -s ../schema schema && echo "linked schema -> ../schema"; fi
	@test -f schema/kcl.mod || { echo "schema/ is missing: clone the schema repository into schema/ or ../schema (pinned version: $(SCHEMA_VERSION))"; exit 1; }
	@v=$$(sed -n 's/^version = "\(.*\)"/\1/p' schema/kcl.mod); [ "$$v" = "$(SCHEMA_VERSION)" ] || \
		echo "note: schema/ is at version $$v, engine/kplan.yaml pins $(SCHEMA_VERSION)"

test: schema
	@rm -f tests/_kcl_test_*.k   # kcl test leaves these behind after compile errors
	cd tests && $(KCL) test ./... $(if $(RUN),--run '$(RUN)')

golden: schema
	$(PYTHON) scripts/golden.py

golden-update: schema
	$(PYTHON) scripts/golden.py --update

validate:
	scripts/validate.sh

lint: schema
	cd engine && $(KCL) lint .

docs-check:
	$(PYTHON) scripts/check_docs.py

manifests-check:
	$(PYTHON) scripts/check_manifests.py

build push version release:
	$(MAKE) -C engine $@

clean:
	rm -rf engine/build tests/_kcl_test_*.k
