# Development guide

For maintainers of the reference engine. The schema has its own repository with its own
`make check` (schema checks in `tests/`, lint, generated reference).

## Repositories

| Repository | Content | Published as |
|------------|---------|--------------|
| schema | the contract: `Application`, `PlatformSettings`, ... with schema checks and their tests | OCI module `kplan/schema` |
| engine (this one) | `engine/`, `examples/`, `tests/`, `docs/`, `scripts/` | OCI module `kplan/engine` (from `engine/`) |

During development the engine, examples and tests use the schema checkout in `schema/` through
path dependencies, so schema and engine changes can be developed and tested together. CI checks
out the schema at the version pinned in `engine/kplan.yaml` (`spec.schema.version`); `make check`
prints a note if the local checkout has a different version.

## Setup

- the schema repository cloned into `schema/`, or the [kplan wrapper](https://github.com/kplan-k8s/kplan)
  with the schema next to this repository (`make schema`, run by `make check`, links `schema/`
  to `../schema`)
- KCL 0.13.x, Python 3 with PyYAML (`pip install pyyaml`)
- for `make validate`: [kubeconform](https://github.com/yannh/kubeconform) 0.7.x and network
  access to `raw.githubusercontent.com`
- network access to `ghcr.io` for the `k8s` KCL module (or a pre-populated `KCL_PKG_PATH`)

## Commands

| Command | What it does |
|---------|--------------|
| `make check` | everything below except `validate`; run before every commit |
| `make test` | KCL test suite in `tests/`; `make test RUN=test_probe` runs matching tests only |
| `make golden` | renders every `examples/apps/*/main.k` and compares with `tests/golden/*.yaml` |
| `make golden-update` | rewrites the golden files; review the diff before committing |
| `make validate` | kubeconform in strict mode against Kubernetes 1.35 and CRD schemas |
| `make lint` | `kcl lint` for `engine/` (the schema repository lints itself) |
| `make docs-check` | checks that the schema reference is current, doc links resolve and snippets match their source |
| `make build`, `make push` | build the engine module in `engine/build`, push it to `$(CUSTOM_OCI)/engine`, e.g. a private registry for tests (no default; the kplan wrapper's settings set it). Official releases are published by the repository's workflow |
| `make manifests-check` | checks that the `kplan.yaml` manifests agree with the KCL sources, e.g. `spec.handlerAPIs` of `engine/kplan.yaml` with `HANDLER_API_VERSIONS` in `engine/api.k` |

CI (`.github/workflows/ci.yml`) runs `make check` and `make validate`.

### Trying a change on an application

To see an engine change in a real application before publishing it, let kplan take the
engine from this checkout:

```sh
export KPLAN_LOCAL=engine:~/projects/kplan/engine     # or auto:~/projects/kplan for every checkout of the wrapper
kplan run <application>    # note: engine 0.1.10 from ~/projects/kplan/engine/engine (KPLAN_LOCAL), the platform names 0.1.9
```

The engine is copied for each run, so an edit shows up in the next `kplan run`; no
`make push` and no change of the platform's `kplan.yaml`. `resolve` ignores `KPLAN_LOCAL`: lock
files keep the published engine. See kplan's
[README](https://github.com/kplan-k8s/cli#usage) for the other tags.

## Test architecture

| Level | Where | Purpose |
|-------|-------|---------|
| Schema validation (negative) | `schema/tests/` (schema repository); `tests/validation_test.k` for engine checks | invalid input fails with the intended message (`runtime.catch`) |
| Behaviour | `tests/workload_test.k`, `network_test.k`, `data_test.k`, `services_test.k` | what the engine generates for each feature |
| Regression | `tests/regression_test.k` | one test per fixed defect |
| Consistency | `assertConsistent` in `tests/helpers.k` | cross-resource invariants, reused by most tests |
| Composition / examples | `tests/examples_test.k`, `tests/guide_test.k` | example packages and guide examples |
| Golden files | `tests/golden/*.yaml`, `scripts/golden.py` | complete output of every instance in `examples/apps/` |
| Kubernetes schema | `scripts/validate.sh` | API schema validity of the golden output |
| Docs | `scripts/check_docs.py` | links, anchors, snippets |

Feature coverage:

| Feature | Behaviour | Invalid input | Edge cases | Composition | Docs example |
|---------|-----------|---------------|------------|-------------|--------------|
| Component kinds → workloads | ✓ | ✓ (cron, names) | ✓ (stateful, task without schedule) | ✓ shop | ✓ |
| Naming | ✓ | ✓ (length) | ✓ (managed services) | ✓ | ✓ |
| Ports, Services, HTTPRoutes | ✓ | ✓ (range, names) | ✓ (hidden, direct, dnsSuffix, headers) | ✓ | ✓ |
| Probes | ✓ | ✓ | ✓ (port references) | ✓ shop | ✓ |
| Sizing | ✓ | — | ✓ (advanced, deprecated `resources`) | ✓ | ✓ |
| Env / resolve | ✓ | ✓ (unknown code, bad ref) | ✓ (TZ) | ✓ | ✓ |
| ConfigMaps | ✓ | ✓ (bad ref) | ✓ (explicit name) | ✓ shop | ✓ |
| Secrets / ExternalSecrets | ✓ | ✓ (providers) | ✓ (mixed targets and providers) | ✓ shop | ✓ |
| Persistence | ✓ | ✓ (no size, bad storage ref) | ✓ (all volume types, subpath) | ✓ shop | ✓ |
| Managed services | ✓ | ✓ (database type) | ✓ (service names, NetTool, Memcached) | ✓ shop | ✓ |
| RBAC | ✓ | — | ✓ (cluster scope) | ✓ shop | ✓ |
| Escape hatches | ✓ | — | — | — | ✓ |

### Writing tests

- Tests are lambdas named `test_*` in `tests/*_test.k`; shared fixtures live in `tests/helpers.k`.
- Build apps with explicit schemas (`schema.ServiceUnit {...}`); plain dicts in union-typed maps
  cannot be type checked.
- Negative tests: `_fails(lambda { ... }, "stable message fragment")`. Do not match full messages.
- Compare k8s-typed values (`EnvVar`, `valueFrom`) field by field; they do not compare equal to
  plain dicts.
- Inside config blocks a bare name resolves to a sibling attribute first:
  `{ p = p.port, proto = p.protocol }` reads `protocol` of the *new* `p`. Use distinct names.

## Definition of done

A change to the public API (schema attributes, engine output, `render`/`renderResources`) is done
when:

1. tests cover the new or changed behaviour (and a regression test exists for a bug fix);
2. golden files are updated and the diff has been reviewed;
3. schema docstrings are updated and the schema's `docs/reference.md` regenerated (`make docs` in the schema repository);
4. guides and the [engine reference](../reference/engine.md) describe the behaviour;
5. `CHANGELOG.md` has an entry, marked **breaking** if existing output or accepted input changes;
6. `make check` and `make validate` pass.

### Checklists

- **New schema attribute:** optional with a default that keeps existing output; docstring; schema
  check if it has invariants; engine support *or* an entry in "fields this engine does not use".
- **Changed default:** treat as breaking; update golden files; explain the migration in the changelog.
- **New validation rule:** negative test; entry in [troubleshooting](../guides/troubleshooting.md);
  changelog note, because previously accepted packages may now fail.
- **Deprecation:** keep the old attribute working, say "Deprecated" in its docstring, add the
  replacement to the guides, and record the planned removal version in the changelog.

## Releases

Release the schema first if the engine needs unreleased schema changes:

1. in `schema/`: `make check`, then `make release` (bumps the version, commits, tags and pushes
   to git; the repository's workflow publishes the module from the tag);
2. set `spec.schema.version` in `engine/kplan.yaml` to the new schema version;
3. in `engine/`: `make release`.


## A private copy, e.g. on Gitea

An organisation's own engine (see [building an engine](../guides/building-an-engine.md)) is
developed the same way in a repository of its own, e.g. on Gitea with Harbor:

- **CI:** Gitea Actions runs `.github/workflows/ci.yml` unchanged if there is no
  `.gitea/workflows/`; it needs Node in the job image and access to GitHub and `ghcr.io`.
  Otherwise run `make check` in a job whose image has KCL and Python with PyYAML, with the schema
  checked out into `schema/`.
- **Releases:** `make release`, then `make build push CUSTOM_OCI=<registry>` after
  `kcl registry login <registry host>`; the repository's workflow publishes only to the official
  registry. Platforms name the engine with its URL in their `kplan.yaml`
  (`engine: { type: oci, url: <registry>/<project>/engine, version: ... }`).
- **Mirrors:** with the schema mirrored too, platforms name it with its URL as well; KCL modules
  the engine depends on by version only (`k8s`) come from `KPLAN_KCL_OCI` where kplan resolves.
  See [delivery](../concepts/architecture.md#delivery-from-registry-to-cluster).

## Engine principles

- **One naming function per resource kind.** Every place that needs the name of a Service,
  ConfigMap or Secret calls the same helper (`_serviceName`, `_configMapNames`, `_secretName`).
- **Platform values beat package values for policy.** `TZ`, probe timing, sizing numbers and
  labels come from the platform; a package cannot override them (a package-defined `TZ` is
  ignored).
- **Fail instead of guessing.** Invalid references and missing platform capabilities are errors
  with a message naming the element and the fix, never silently dropped output.
- **Escape hatches are explicit.** `advancedDict` / `advancedList` exist on components, units,
  sizing, volumes, RBAC and the application. They bypass validation and should be the exception.
- **Deterministic output.** The output depends only on the inputs plus three documented
  overrides (`instanceName`, `instanceNamespace`, `instanceStage` options and the corresponding
  ArgoCD environment variables). Golden files in `tests/golden/` lock it down.

## Where information lives

| Information | Source of truth |
|-------------|-----------------|
| attributes, types, defaults of the schema | docstrings in the schema repository, rendered there as `docs/reference.md`; the engine docs link to it at the pinned schema version |
| what the engine generates | `engine/*.k`, described in `reference/engine.md`, locked down by `tests/` and `tests/golden/` |
| usage examples | `examples/packages/*/*.k` and `examples/apps/*/main.k` (rendered and validated by `make check`); docs embed them as checked snippets |
| concepts and how-tos | hand-written pages in `docs/` |
| decisions and their reasons | `CHANGELOG.md` |

Documentation is plain Markdown rendered by GitHub (including Mermaid diagrams). `make docs-check`
verifies links, anchors and snippets.
