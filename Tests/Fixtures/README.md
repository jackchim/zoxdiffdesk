# Test fixtures

`golden/` holds the M0-03 corpus: `<case>.zdiff` is the exact output of the diff-tree command
the app runs, and `<case>.json` is the parse result written by the independent reference
reader in `Tools/golden/reference_parser.py`. Never edit either by hand; regenerate with
`Tools/golden/make-golden.sh` and check with `ci/check-golden.sh`.

`schema/` holds one review database per released schema version (M2-25, design plan §10b),
as SQL: `schema-vN.sql` is the database a build of version N leaves behind, with one row of
every kind. `make-schema-fixtures.py vN` writes the file for a new version once, when that
version ships; released files are never regenerated or edited. `MigrationFixtureTests` loads
each one, checks that its schema still matches the migrations, and migrates it to the newest
version.
