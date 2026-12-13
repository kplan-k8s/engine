#!/usr/bin/env python3
"""Golden-file tests: render every instance examples/apps/<name>/main.k and compare with tests/golden/<name>.yaml.

Output is normalised (keys sorted, YAML re-serialised) so only semantic changes show up.
Expected files are never rewritten during a normal run; use --update and review the diff.

  scripts/golden.py            # compare, exit 1 on difference
  scripts/golden.py --update   # rewrite expected files
  scripts/golden.py --out DIR  # additionally write normalised output to DIR (for kubeconform)
"""
import argparse
import difflib
import os
import pathlib
import subprocess
import sys

import yaml

ROOT = pathlib.Path(__file__).resolve().parent.parent
APPS = ROOT / "examples" / "apps"
GOLDEN = ROOT / "tests" / "golden"


def render(app: pathlib.Path) -> str:
    """Renders the instance in the directory app (its main.k), with the kcl.mod of examples/apps."""
    # Instance name/namespace fall back to ArgoCD variables; unset them for reproducible output.
    env = {k: v for k, v in os.environ.items() if k not in ("ARGOCD_APP_NAME", "ARGOCD_APP_NAMESPACE")}
    proc = subprocess.run(["kcl", "run", f"{app.name}/main.k"], cwd=app.parent, env=env, capture_output=True, text=True)
    if proc.returncode != 0:
        sys.exit(f"rendering {app.relative_to(ROOT)} failed:\n{proc.stdout}{proc.stderr}")
    docs = [d for d in yaml.safe_load_all(proc.stdout) if d is not None]
    return yaml.safe_dump_all(docs, sort_keys=True, default_flow_style=False, allow_unicode=True, width=1000)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--update", action="store_true", help="rewrite expected files")
    parser.add_argument("--out", type=pathlib.Path, help="write normalised output to this directory")
    args = parser.parse_args()

    failed = []
    for app in sorted(p.parent for p in APPS.glob("*/main.k")):
        actual = render(app)
        expected_file = GOLDEN / f"{app.name}.yaml"
        if args.out:
            args.out.mkdir(parents=True, exist_ok=True)
            (args.out / f"{app.name}.yaml").write_text(actual)
        if args.update:
            expected_file.write_text(actual)
            print(f"updated {expected_file.relative_to(ROOT)}")
            continue
        expected = expected_file.read_text() if expected_file.exists() else ""
        if actual != expected:
            failed.append(app.name)
            sys.stdout.writelines(difflib.unified_diff(
                expected.splitlines(keepends=True), actual.splitlines(keepends=True),
                fromfile=f"tests/golden/{app.name}.yaml (expected)", tofile=f"examples/apps/{app.name}/main.k (rendered)"))
        else:
            print(f"ok   {app.name}")
    if failed:
        print(f"\nGolden mismatch for: {', '.join(failed)}.\n"
              "If the change is intended, run `make golden-update` and review the diff.", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
