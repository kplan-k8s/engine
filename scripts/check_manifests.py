#!/usr/bin/env python3
"""Check the kplan.yaml manifests against the KCL sources they describe.

kplan reads the manifests without running KCL, so they must agree with the code:

1. `spec.handlerAPIs` of engine/kplan.yaml equals `HANDLER_API_VERSIONS` in engine/api.k.
2. Every handler in examples/handlers has a `KPlanHandler` manifest whose version matches its
   kcl.mod, whose schema version the engine renders (from `compatible.packages` of
   schema/kplan.yaml up to the engine's schema version), whose `handlerAPI` the engine supports and
   matches `getAPI()`, and whose `schemas` are exactly the schemas extending
   schema.CustomResource in the module.
3. examples/platform/handlers.k and examples/crs/ are what kplan generates for the handlers
   the example platform depends on (dependencies of examples/platform/kcl.mod other than
   `schema` and `engine`): they are the golden files of kplan's generator. The expected files
   are built here with the generator's format; the leading comment block is ignored.
"""
import pathlib
import re
import sys

import yaml

ROOT = pathlib.Path(__file__).resolve().parent.parent


def handler_api_versions() -> list:
    m = re.search(r"^HANDLER_API_VERSIONS\s*=\s*\[([^\]]*)\]", (ROOT / "engine/api.k").read_text(), re.M)
    if not m:
        return None
    return [int(v) for v in m.group(1).replace(" ", "").split(",") if v]


def check_engine() -> list:
    manifest = yaml.safe_load((ROOT / "engine/kplan.yaml").read_text())
    declared = (manifest.get("spec") or {}).get("handlerAPIs")
    actual = handler_api_versions()
    if actual is None:
        return ["engine/api.k: HANDLER_API_VERSIONS not found"]
    if declared != actual:
        return [f"engine/kplan.yaml: spec.handlerAPIs is {declared}, engine/api.k has HANDLER_API_VERSIONS = {actual}"]
    return []


def kcl_mod_version(module: pathlib.Path) -> str:
    m = re.search(r'^version\s*=\s*"([^"]*)"', (module / "kcl.mod").read_text(), re.M)
    return m.group(1) if m else None


def version_key(v) -> tuple:
    return tuple(int(p) for p in str(v).split("."))


def schema_compatible_packages(engine_schema: str) -> str:
    """compatible.packages of the schema checkout; a schema without kplan.yaml renders its own
    version only."""
    path = ROOT / "schema/kplan.yaml"
    if not path.exists():
        return engine_schema
    return str(((yaml.safe_load(path.read_text()).get("spec") or {}).get("compatible") or {}).get("packages") or engine_schema)


def kcl_sources(module: pathlib.Path) -> str:
    return "\n".join(f.read_text() for f in sorted(module.glob("*.k")))


def check_handlers() -> list:
    engine = yaml.safe_load((ROOT / "engine/kplan.yaml").read_text())["spec"]
    problems = []
    for module in sorted(p for p in (ROOT / "examples/handlers").iterdir() if (p / "kcl.mod").exists()):
        rel = module.relative_to(ROOT)
        path = module / "kplan.yaml"
        if not path.exists():
            problems.append(f"{rel}: kplan.yaml is missing")
            continue
        manifest = yaml.safe_load(path.read_text())
        spec = manifest.get("spec") or {}
        if manifest.get("kind") != "KPlanHandler":
            problems.append(f"{rel}/kplan.yaml: kind must be KPlanHandler")
        if str(manifest.get("version")) != kcl_mod_version(module):
            problems.append(f"{rel}/kplan.yaml: version {manifest.get('version')} differs from kcl.mod ({kcl_mod_version(module)})")
        version = str((spec.get("schema") or {}).get("version"))
        latest = str(engine["schema"]["version"])
        oldest = schema_compatible_packages(latest)
        if not version_key(oldest) <= version_key(version) <= version_key(latest):
            problems.append(f"{rel}/kplan.yaml: schema version {version} is not rendered by the engine ({oldest} – {latest})")
        api = spec.get("handlerAPI")
        if api not in (engine.get("handlerAPIs") or []):
            problems.append(f"{rel}/kplan.yaml: handlerAPI {api} is not supported by the engine ({engine.get('handlerAPIs')})")
        src = kcl_sources(module)
        m = re.search(r"getAPI\s*=\s*lambda\s*->\s*int\s*\{\s*(\d+)\s*\}", src)
        if not m or int(m.group(1)) != api:
            problems.append(f"{rel}/kplan.yaml: handlerAPI {api} differs from getAPI() ({m.group(1) if m else 'not found'})")
        actual = re.findall(r"^schema\s+(\w+)\s*\(\s*schema\.CustomResource\s*\)", src, re.M)
        if (spec.get("schemas") or []) != actual:
            problems.append(f"{rel}/kplan.yaml: schemas {spec.get('schemas')} differ from the module's ({actual})")
    return problems


def kcl_mod_dependencies(module: pathlib.Path) -> list:
    text = (module / "kcl.mod").read_text()
    deps = text.split("[dependencies]", 1)[1] if "[dependencies]" in text else ""
    return re.findall(r"^(\w+)\s*=", deps, re.M)


def without_header(text: str) -> str:
    lines = text.splitlines()
    while lines and lines[0].startswith("#"):
        lines.pop(0)
    return "\n".join(lines).strip("\n") + "\n"


def expected_handlers_k(handlers: list) -> str:
    entries = "".join(
        f"""        {h} = schema.CustomResourceHandler {{
            handler = {h}.handler
            if config?.{h}?.kinds:
                kinds = config.{h}.kinds
            settings = config?.{h}?.settings or {{}}
        }}
"""
        for h in handlers
    )
    body = "{\n" + entries + "    }" if handlers else "{}"
    imports = "".join(f"import {h}\n" for h in handlers)
    return f"""import schema
{imports}
customResources = lambda config: {{str: {{str:}}}} -> {{str: schema.CustomResourceHandler}} {{
    {body}
}}
"""


def expected_crs_k(handlers: list, schemas: dict) -> str:
    if not handlers:
        return "\n"
    imports = "".join(f"import {h}\n" for h in handlers)
    aliases = "".join(f"type {s} = {h}.{s}\n" for h in handlers for s in schemas[h])
    return imports + "\n" + aliases


def check_generated() -> list:
    platform = ROOT / "examples/platform"
    handlers = [d for d in kcl_mod_dependencies(platform) if d not in ("schema", "engine")]
    schemas = {}
    problems = []
    for h in handlers:
        path = ROOT / "examples/handlers" / h / "kplan.yaml"
        if not path.exists():
            problems.append(f"examples/platform/kcl.mod: handler '{h}' has no manifest {path.relative_to(ROOT)}")
            continue
        schemas[h] = (yaml.safe_load(path.read_text()).get("spec") or {}).get("schemas") or []
    if problems:
        return problems
    for rel, expected in [
        ("examples/platform/handlers.k", expected_handlers_k(handlers)),
        ("examples/crs/crs.k", expected_crs_k(handlers, schemas)),
    ]:
        actual = without_header((ROOT / rel).read_text())
        if actual != expected:
            problems.append(f"{rel}: differs from the generated format; expected:\n{expected}")
    if kcl_mod_dependencies(ROOT / "examples/crs") != handlers:
        problems.append(f"examples/crs/kcl.mod: dependencies {kcl_mod_dependencies(ROOT / 'examples/crs')} differ from the platform's handlers {handlers}")
    return problems


def main() -> int:
    problems = check_engine() + check_handlers() + check_generated()
    for p in problems:
        print(p, file=sys.stderr)
    print(f"checked manifests: {len(problems)} problem(s)")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
