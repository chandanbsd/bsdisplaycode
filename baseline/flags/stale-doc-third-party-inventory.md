# The inventory and the license check point at a moved file
kind: stale-doc
about: THIRD_PARTY_INVENTORY.json

The CPython and typeshed entries name `Packages/ReaderIntelligence/Sources/ReaderIntelligence/PythonSourcePins.swift`, which is now in the `Python/` folder below it. `PYTHON_PINS_PATH` in `Scripts/check-licenses.py` has the old path too. The script skips a missing file, so it reports 0 errors without comparing these pins. On a copy with a changed typeshed commit it still passed, and failed once the file was at the old path. Correct the path in both files and make a missing pins file an error. `THIRD_PARTY_NOTICES.md` also lists only the Python sources as downloaded, not the Swift and Java ones.
