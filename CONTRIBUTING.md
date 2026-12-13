# Contributing

1. Read the [development guide](docs/contributing/development.md): setup, commands, test
   architecture and the definition of done.
2. Make your change with tests. For bug fixes, add a regression test that fails without the fix.
3. Run `make check` (and `make validate` if engine output changed). If golden files change,
   run `make golden-update` and review the diff.
4. Update docstrings, docs and `CHANGELOG.md`.

Changes that alter the names of generated resources, remove schema attributes or reject
previously accepted input are breaking. Discuss them in an issue first.
