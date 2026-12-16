# Design: packages and platforms on different schema versions

Status: implemented and released, 2026-12-12: kplan 0.11.0, schema 0.1.18, engine 0.1.25.

## Problem

A package, the engine, the platform's settings and every handler must name the same schema version
(`cli/internal/kplan/common.go`). A new schema version therefore moves everything at once:
releasing schema 0.1.17 meant a new platform and a commit touching all 75 packages. A package
can't be held back, and a single package can't move to a new schema on its own.

## Goals

- **Package author:** writes a package for a specific schema version. A new schema doesn't force
  a new package version.
- **Service owner:** names a package version and a platform version. A new package version
  changes only that reference. A new platform version doesn't force anything else.
- **Platform owner:** one set of settings serves many schema versions. Changing the settings
  doesn't affect service owners until they take the new platform version.
- **Failure:** if the platform can't render a package's schema version, `kplan resolve`
  fails in the service owner's pull request, with a message saying what's missing.

## Decided

- **The platform stays locked.** The application names an exact platform version, as today.
  Unlocking would let platform owners change the cluster without the service owners, but it
  brings other problems: Argo CD's per-commit manifest cache, engine changes reaching running
  instances, database servers switched under an instance, and no way to tell from a commit what
  was deployed.
- **Resolve chooses the settings.** A platform version contains several settings, and
  `kplan resolve` chooses one by the package's schema version. A package upgrade then no
  longer needs a platform upgrade, as long as the platform has settings for the package's
  schema.
- **A. Compatibility is declared by the schema,** in a new `schema/kplan.yaml` (section 1). The
  schema author knows when something broke, and it's a single source.
- **B. The list is called `toolchains`.** An entry is an engine plus the settings written for
  it, like a compiler with its configuration; "engines" names only half of it, "targets" sounds
  like clusters and "profiles" is used for probe timing.
- **C. Shared settings are internal KCL modules,** referenced by a path inside the platform
  (section 2). How to structure them is up to the platform owner; the CLI enforces that they are
  path dependencies only.
- **D. The package library tests the exact specification.** Each test instance is resolved and
  rendered as its `kplan.yaml` states, with the normal choice of toolchain. No platform is built on
  the fly (section 5).
- **E. No promise about immutable fields.** Any update of the schema, the engine or the platform
  can change an immutable field, e.g. a storage class in `volumeClaimTemplates`. Catching that at
  resolve would need the previous versions, which may no longer be available, and a test of the
  engine alone would only cover one of these sources. Engine output changes stay visible in the
  golden files and the changelog, as today; names of generated resources remain stable.
- **F. Versioning:** `KPlanPlatform` `v1alpha2`; a new minor version of kplan; the CLI still
  reads the old format, with a deprecation date.

## Proposal

### 1. The schema declares how far back it's compatible

The engine implements exactly one schema version, the one in its `kcl.mod`. Whether a package
written for an older schema version still renders with it depends only on how the schema
changed in between. Only the schema author knows that. So each schema release declares two
lower bounds:

```yaml
# schema/kplan.yaml (new)
apiVersion: kplan.io/v1alpha1
kind: KPlanSchema
version: 0.2.0
spec:
  compatible:
    packages: 0.1.0   # packages written for 0.1.0 or later render with this schema
    settings: 0.2.0   # platform settings written for 0.2.0 or later
```

There are two bounds because the schema has two contracts. One is for packages (`Application`,
`Data` and so on), the other for platforms (`PlatformSettings`). A breaking change to the
settings only concerns platform owners. It doesn't make every package incompatible.

**What counts as compatible.** These rules make "compatible" checkable in review. Part of them
is already in `engine/docs/compatibility.md` (Stability).

| Allowed without raising the bound | Raises the bound (breaking) |
|---|---|
| new optional attributes, new schemas | removing or renaming an attribute |
| new values in a union (`"a" \| "b" \| "c"`) | a new required attribute |
| checks that only concern new attributes | stricter checks on existing attributes (e.g. 0.1.8, volume names) |
| new data types, services, codes | changing a default |
| a new settings attribute the engine has a default for, or needs only when a package uses the feature (e.g. `certificates`) | a new settings attribute the engine needs for every render |

The last row is what lets an engine render with settings written for an older schema version:
anything platform settings usually define needs a default in the engine, or a failure only for
the packages that use it.

### 2. A platform has several toolchains

Each toolchain is an engine with the platform settings written for it, plus that engine's
handlers. The toolchains are a plain list without names:

```yaml
# platform/kplan.yaml
apiVersion: kplan.io/v1alpha2
kind: KPlanPlatform
version: 0.2.0
spec:
  toolchains:
    - engine: { type: oci, url: ghcr.io/kplan-k8s/engine, version: 0.2.3 }
      schema: { version: 0.2.0 }     # the settings' schema version
      path: settings/0.2             # settings module: settings.k, ...
      handlers: { ... }
    - engine: { type: oci, url: ghcr.io/kplan-k8s/engine, version: 0.1.24 }
      schema: { version: 0.1.17 }
      path: settings/0.1
```

- **No names.** Names would only matter if a toolchain had to be found again in another platform
  version, and nothing needs that: the lock pins the platform by digest, so an index always
  refers to the same list (section 4). Messages and the lock identify a toolchain by its index and
  engine version, which the CLI fills in, e.g. `toolchain 2 (engine 0.1.24)`.
- **Toolchains are not environments.** Test and production clusters are separate platforms
  ([platform layers](platform-layers.md)). A toolchain only covers a range of schema versions.
- **Same import path in every toolchain.** Applications import `platform` and use `platform.settings`. The CLI maps the
  module `platform` to the selected toolchain's directory, so `main.k` stays the same whichever
  toolchain is chosen.
- **Shared settings are internal modules.** Settings that are the same for all toolchains
  (domains, network ranges, database servers) can live in KCL modules inside the platform,
  which a toolchain's settings name as path dependencies. The CLI accepts nothing else: no OCI or
  git sources, and no path leading outside the platform. So they are covered by the platform's
  digest, and nothing extra is fetched or locked. The CLI keeps these dependencies in the `kcl.mod`
  it writes for the toolchain, which today names only the schema and the handlers (`render.go`). A
  shared module is compiled against the chosen toolchain's schema, so if it uses schema types, it
  must work with every toolchain's schema; plain data avoids that.
- **Usually one toolchain.** A platform needs a second toolchain only after a breaking change for
  packages, and only until the remaining packages have moved.
- **The old format still works.** A `v1alpha1` platform is read as a single toolchain.

### 3. Selecting the toolchain

For a package written for schema `P`, a toolchain fits if:

    schema(engine).compatible.packages  <=  P  <=  schema version of the engine

The settings must also fit their engine:
`schema(engine).compatible.settings <= settings' schema <= schema version of the engine`. This
is checked when the platform is released and again on resolve.

- **The upper bound is the engine's schema version.** The engine can't implement a schema it
  doesn't know, and KCL fails to compile a package that uses newer attributes anyway.
- **The lower bound comes from the schema, not from the platform.** The platform owner declares
  no range. It follows from the engine they chose.
- **The platform's own schema version is neither bound.** It only states what the settings were
  written for. Using it as the minimum for packages would make the platform owner raise it just
  to exclude old packages. Using it as the maximum would turn away packages between the
  settings' version and the engine's for no reason. A maximum without a minimum would also
  accept packages from before a breaking change.

**If several toolchains fit, the one with the newest engine wins,** wherever it is in the list.
This is deterministic: the platform version is locked, so the same platform and package
versions always give the same toolchain. A platform owner who adds a newer toolchain moves every
package that can move, and does it with the next platform version, not silently. `kplan`
warns about a toolchain whose whole range is covered by a newer one, because it's never chosen.
The list needs no particular order.

**Handlers belong to a toolchain.** Their schema version follows the same rule as a package's, and
their `handlerAPI` must be one the toolchain's engine supports.

### 4. Resolve, lock and render

- **Resolve:**
  - fetches the platform version, the engines of its toolchains and their schemas' `kplan.yaml`;
  - chooses the toolchain;
  - writes the lock file (below).
- **Lock file:**
  - the platform with its digest, as today. This pins the whole list of toolchains and every
    toolchain's settings;
  - the index of the chosen toolchain (`toolchain: <n>` in the platform's entry); the chosen
    engine's version is in the engine's entry next to it, for readable lock diffs;
  - that toolchain's engine, schema and handlers with their digests.

  The engines of the other toolchains are not locked: resolve only reads them to choose.
- **When the toolchain is chosen again:** only on resolve, i.e. when the service owner changes the
  package or the platform version. A platform republished under the same version gets a new
  digest, so render fails with a stale lock, as today: a platform owner can't swap the toolchains
  under a locked application.
- **Render:** uses only the lock and never chooses. The CLI sets the `schema` dependency of the
  application's `kcl.mod` to the toolchain's engine schema. The package root's `kcl.mod` has no
  dependencies, so nothing else changes.
- **Errors:**
  - `package needs schema 0.2.4, platform 0.3.1 renders at most 0.2.3 (toolchain 1, engine 0.2.3):
    upgrade the platform`;
  - `package needs schema 0.1.9, platform 0.3.1 supports 0.2.0 – 0.2.3: upgrade the package or
    use a platform with an older toolchain`.
- **Describe:** `kplan describe` shows the toolchain and the range of each toolchain.

### 5. Packages

- **Meaning of the version.** `spec.schema.version` in a package's `kplan.yaml` means "written
  for this version" and so works as a minimum. The field keeps its name. Existing packages need
  no change.
- **A new schema release touches no packages.** A package raises its version only when it uses
  something new, e.g. `Certificate` needs 0.1.17.
- **Testing in the package library:** `make check` resolves and renders each test instance as
  its `kplan.yaml` states, with the reference platform (decision D). That shows held-back
  packages still work with the reference platform's engine. It doesn't show that a package's
  version is an honest minimum: a package that uses something newer than its version fails only
  with an engine between the two, and then with a KCL compile error at render, never with wrong
  output.

### 6. Platforms

- **CI:** renders the package library against every toolchain. This shows the platform owner what
  a new platform version changes before service owners take it.
- **Docs:** `docs/settings.md` describes toolchains, shared modules and when to add or drop a
  toolchain. Dropping a toolchain is announced, because service owners with old packages then have to
  upgrade those packages before taking that platform version.

## Scenarios

| | Today | With toolchains |
|---|---|---|
| New schema 0.1.18, additive | new platform, all packages, all test instances | schema and engine, then the platform's engine; packages unchanged |
| One package uses a new feature | everything moves | that package raises its schema version; service owners need a platform whose engine has it |
| Holding back a package | impossible | it keeps its version; it renders with the newest fitting toolchain |
| Breaking change for packages | everything moves | the platform adds a toolchain with the new engine and keeps the old one while it's needed; packages move one at a time |
| Breaking change for settings only | everything moves | the platform rewrites its settings for the new engine; packages are not affected |
| Platform owner changes settings | new platform version, service owners take it | the same; nothing else is forced |

## Open decisions

None at the moment.

## Implementation order

1. **Schema:** `kplan.yaml` with `compatible`; the rules in the docs; first
   release with the bounds of the implementation notes.
2. **CLI:**
   - reading the schema manifest and platform toolchains (`spec.go`);
   - selection and its errors (`common.go`), replacing the equality check;
   - the lock file with the index and engine version of the toolchain;
   - the toolchains' path dependencies in their `kcl.mod`, rejecting other sources and paths
     outside the platform;
   - `describe`;
   - tests for the scenarios above.
3. **Engine:** docs (compatibility, package author tutorial); defaults for settings
   attributes, where missing.
4. **Platform:** `toolchains` with a single toolchain; CI rendering the library; docs.
5. **Package library and template:** docs on what `spec.schema.version` means; packages stay as
   they are; the package skill states the rule ("raise it only when you use something new").

## Implementation notes

- **First bounds:** 0.1.17 for packages and settings: all packages and platforms in use are on
  0.1.17. The last breaks would have allowed 0.1.16 (handlers), 0.1.10 (packages) and 0.1.6
  (settings).
- **Schemas without a manifest** (before 0.1.18) are compatible with their own version only, as
  before.
- **`kplan versions`:** the schema version of packages, handlers and toolchains is a
  minimum. It is never reported as outdated and `versions update` leaves it, so `make upgrade` of
  a package library only moves the test instances' platform; `# kplan:hold` is no longer needed.
- **Toolchain directories:** `path` and the paths of `dependencies` are relative to the
  platform's `kplan.yaml` and must stay inside it; `"."` is the platform's directory.
  `dependencies` default to `type: path`.

## Not pursued

- **Unlocked platforms:** see Decided.
- **An engine for several incompatible schema versions (conversion, like Kubernetes API
  versions):** two toolchains cover the transition with far less code.
- **A semver major version as the compatibility line:** a single number can't tell a break for
  packages from a break for settings, and before 1.0 it would mean minor versions.
