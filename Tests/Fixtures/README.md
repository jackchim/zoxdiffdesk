# Test fixtures

`golden/` holds the M0-03 corpus: `<case>.zdiff` is the exact output of the diff-tree command
the app runs, and `<case>.json` is the parse result written by the independent reference
reader in `Tools/golden/reference_parser.py`. Never edit either by hand; regenerate with
`Tools/golden/make-golden.sh` and check with `ci/check-golden.sh`.
