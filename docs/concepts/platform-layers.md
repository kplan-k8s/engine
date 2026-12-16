# Design: several platforms from layered directories

Status: proposed, 2026-12-16.

## Problem

A platform module has one set of toolchains. kplan chooses a toolchain by the package's schema
version, never by the cluster. So when one cluster has to stay on an older engine while the
others move on, the platform has to be split:

- **A new repository** for that cluster, with its own workflows, releases and settings.
- **Merging back** once the cluster has caught up.

Several clusters in one module have a second problem: their settings files need different names
(`prod.k`, `lab.k`). An application's `main.k` imports one of them (`import platform.prod`), so the
same application can't use the same `main.k` on two clusters.

## Goals

- **Platform owner:**
  - Keeps the settings of many clusters in one repository, or in several, as they choose.
  - Shares values and code between clusters without copying them.
  - Gives one cluster a different engine, schema or handlers, and later takes that back, by
    editing files, not by moving them between repositories.
- **Service owner:** an application's `main.k` is the same on every cluster. The cluster's
  platform is named in one `kplan.yaml` per cluster directory of the application repository,
  as today.
- **kplan and the Argo CD plugin** render a platform as they do today: one flat module, read from
  a registry.

## Decided

- **One artifact per platform.** Each platform is built and published on its own, as
  `<base>/platforms/<name>:<version>`. `<base>` is the registry base of the owner, e.g.
  `ghcr.io/kplan-k8s` or `CUSTOM_OCI`. Application specs refer to it as to any platform today.
- **The repository layout is up to the platform owner:** one repository per platform, or one for
  many, with directories nested to any depth.
- **Layers are merged when the platform is built**, not when an application is rendered. The
  directories from the top down to the platform's own directory are layered. A lower directory
  overrides the files of the upper ones, and the values of their `kplan.yaml`.
- **`toolchains` is one value.** A lower `kplan.yaml` that sets it replaces the whole list. The
  other values are overridden one by one.
- **kplan merges.** `kplan platform build` writes the merged platform. The Makefile and the
  workflows use it, and so does kplan itself for a platform read from a path source, so that a local
  render sees exactly what will be published.
- **The toolchain's `path` stays.** A platform with two toolchains whose settings are written for
  different schema versions keeps them in two directories.
- **Applications import the platform package itself:** `import platform`, then `platform.settings`.
  KCL reads every `.k` file of the settings directory as one package, so file names don't matter,
  and KCL rejects a second definition of `settings`.
- **A platform is a leaf.** The directories above it are bases; there are no platforms below a
  platform.
- **No removal of inherited files.** A lower layer can override a file, not remove it.
- **`dependencies` stay as they are:** a toolchain's path modules inside the platform.
- **The registry path changes once.** Application repositories change the `url` of their platform
  from `…/platform` to `…/platforms/<name>`, one line per cluster directory.
- **Git sources** remain for repositories with a single platform at the top; layered platforms
  are read from a registry or a path.

## Proposal

### 1. Layout

```
platforms/                      a repository (or a directory of one)
  kplan.yaml                    base: toolchains, handlers shared by all clusters
  common/                       shared code, merged into every platform below
    defaults.k
  settings.k                    shared settings, overridden where a cluster needs its own
  prod/
    kplan.yaml                  platform "prod": version
    settings.k                  its settings
  lab/
    kplan.yaml                  platform "lab": version, toolchains with an older engine
    settings.k
  test/
    kplan.yaml                  platform "test": version only, everything else from above
  apps/                         test instances, one directory per platform
```

- **A platform** is a directory whose own `kplan.yaml` has a `version`. The directories above it,
  as long as each has a `kplan.yaml` of kind `KPlanPlatform`, are its bases. A base has no
  `version` and is never published on its own. A platform has no platforms or bases below it.
- **The name** of a platform is its directory's name, or `name` in its own `kplan.yaml`. It is
  only used for the registry path (`platforms/<name>`) and the tags; KCL always imports the
  platform as `platform`, whatever its name. `name` is never inherited, so two platforms can't get
  the same name from a base.
- **`make check` validates names:** a name must be a valid path component of an OCI repository
  (lowercase letters and digits, separated by `.`, `_` or `-`). A directory whose name isn't, e.g.
  `Lab` or `lab cluster`, needs a valid `name`, and the message says so. Two platforms with the
  same name in a repository fail too.

### 2. Merging the files

The build writes the platform into one directory:

- **What is merged:** every `*.k` file and every subdirectory that contains no `kplan.yaml` at
  any depth, i.e. shared code, not other platforms or bases. Hidden directories, `apps/` (test
  instances), `build/`, `docs/` and directories with a file `DO_NOT_PUBLISH` are left out.
- **Order:** from the top layer down to the platform's directory. A file with the same relative
  path in a lower layer replaces the upper one, also inside subdirectories.
- **`kcl.mod`:** written by the build, with the name `platform` and the platform's version. The
  repository's `kcl.mod` files are for linting and editors only, as today.
- **`kplan.yaml`:** merged as in section 3, and written as a flat platform manifest of today's
  format (`kplan.io/v1alpha2`), without bases. Older kplan versions and the Argo CD plugin render
  it unchanged.

### 3. Merging `kplan.yaml`

| Value | Merge |
|---|---|
| `apiVersion`, `kind` | must be the same in every layer |
| `version` | the platform's own; a base has none |
| `name` | the platform's own, default its directory's name |
| `spec.toolchains` | the nearest layer that sets it, as a whole list |

- **Toolchains usually live in a base.** All platforms below it share the engine, the schema and
  the handlers, and move to a new engine with one change. A platform sets its own `toolchains`
  only while it differs, e.g. a cluster that has to stay on an older engine; deleting them later
  makes it follow the base again.
- **Why the whole list:** merging toolchains one by one would need a key to match them, and
  neither the position nor the engine version is stable: a new engine changes both. Replacing the
  list keeps a platform's toolchains readable in one place, at the cost of repeating a toolchain
  where a platform differs only a little.
- **Paths inside toolchains** (`path`, path `dependencies`) are relative to the merged directory.
  The same `path: .` therefore works for every platform below a base.
- **Handlers** belong to a toolchain and are replaced with it. A platform that only needs one more
  handler repeats the toolchain.
- **Provenance:** the merged `kplan.yaml` records the layers it was built from, as a comment, e.g.
  `# built from: platforms/kplan.yaml, platforms/lab/kplan.yaml`.

### 4. Names and registry paths

- **Published as** `<base>/platforms/<name>`, e.g. `ghcr.io/kplan-k8s/platforms/prod` or
  `harbor.example.com/kplan/platforms/lab`.
- **Applications** import `platform` and use `platform.settings` on every cluster. The settings
  can be spread over several files, with any names. All files of the settings directory, from all
  layers, form one KCL package: top-level names must be unique across them, unless a lower layer
  overrides the whole file.
- **Existing applications** importing `platform.prod` keep working as long as the platform has a
  file `prod.k`; moving them to `import platform` is a separate change.
- **Application specs** of a cluster directory name its platform:
  `platform: { type: oci, url: ghcr.io/kplan-k8s/platforms/lab, version: 0.1.3 }`. Their format
  doesn't change.

### 5. Building, sources and local development

- **`kplan platform build <dir> <out>`:** merges the platform in `<dir>` into `<out>`, and checks
  the name, the version, the settings file and that every layer is a `KPlanPlatform`. The module
  Makefile's `build` uses it for each platform.
- **OCI sources:** unchanged. A published platform is already merged.
- **Path sources:** a path naming a platform directory is merged by kplan before rendering, into
  its workspace. Test instances (`type: path`) and `KPLAN_LOCAL` therefore see the merged
  platform. `KPLAN_LOCAL=auto:` maps `…/platforms/<name>` to the directory of that name in a
  checkout.
- **Git sources:** a repository with several platforms can't be named by URL and tag alone. A
  layered platform is read from a registry or a path. `type: git` remains for repositories with a
  single platform at the top.

### 6. Versions, releases and publishing

Each platform has its own version, so they work like packages in a package library:

- **Tags** `<name>/<version>`, e.g. `lab/0.1.3`; a repository with a single platform keeps plain
  version tags.
- **`make version P=<name>` and `make release P=<name>`** set and tag one platform.
- **`make changed BASE=<ref>`** lists the platforms a change affects: a file in a platform's
  directory, or in any of its bases. A change in a base therefore lists every platform below it.
  Each of them needs a new version before it is published with the change.
- **Publishing:** a tag publishes that platform, a merged pull request with the label `release`
  the platforms whose version it raised, as the package library does.
- **Checks:** pull requests check only the platforms they change (`make check-changed`), the
  default branch all of them.

### 7. Test instances

- **One directory per platform** below `apps/`, e.g. `apps/lab/hello/`, with an `apps/lab/kplan.yaml`
  naming the platform by path: `platform: { type: path, url: ../../lab }`.
- **Rendering** merges the platform (section 5), so the test instances test exactly what is
  published.

### 8. Restricting platforms to clusters (later)

The plugin can't see which cluster an Argo CD Application deploys to: Argo CD passes the
application's name, namespace, revision and source, and the Kubernetes version. Two ways to
close the gap later:

- **The Application's plugin environment** names the platform the cluster takes, e.g.
  `KPLAN_PLATFORMS=lab`, set per cluster by an ApplicationSet. kplan refuses to render a spec
  whose platform has another name.
- **The plugin's own environment** lists the platforms allowed, if an Argo CD instance deploys to
  one cluster only.

The platform's name in its registry path makes either check simple.

## Scenarios

| | Today | With layers |
|---|---|---|
| One cluster can't take a new engine | a new repository for that cluster | its directory sets the old `toolchains`; the base moves on |
| That cluster catches up | merge the repository back | delete its `toolchains`; it inherits the base again |
| A value shared by all clusters changes | one platform release | one change in the base; a new version of each platform below |
| A cluster needs one more handler | — | its `toolchains`, with the handler |
| An application on two clusters | two `main.k` with different imports | the same `main.k` (`import platform`); the cluster's `kplan.yaml` names the platform |
| One platform in its own repository | as today | as today, published as `platforms/<name>` |

## Open decisions

- **Handlers without repeating the toolchain**, e.g. `handlers` on the platform level added to
  every toolchain: not now; a later extension if platforms often differ only in handlers.

## Implementation order

1. **CLI:**
   - the merge (`spec`: layers, names, `kplan.yaml` merge), `kplan platform build`;
   - merging for path sources, `KPLAN_LOCAL` mapping of `platforms/<name>`;
   - tests for the scenarios above.
2. **Module Makefile and platform template:**
   - `build` and `push` per platform, `version`, `release`, `changed`, `check-changed` with
     `P=<name>`, tags `<name>/<version>`;
   - the workflows as in the package library;
   - the template as a repository with one platform (`reference`) and a base, test instances per
     platform, `import platform`; docs (`docs/settings.md`, README).
3. **Package library and template:** the test instances' platform at `platforms/reference`,
   `import platform`.
4. **Engine docs:** getting started and the tutorials with the new registry path and
   `import platform`.

kplan renders a published layered platform with any version that renders today's platforms; only
building and path sources need the new kplan.

## Not pursued

- **A cluster directory selected by the application spec** (`platform: { …, path: lab }`) with
  overlays resolved at render time: it changes the application spec and the lock file, and every
  kplan and plugin version would have to understand layers.
- **One repository per cluster:** the overhead this design removes.
