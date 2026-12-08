# The deployment guide predates the TestFlight preparation
kind: stale-doc
about: baseline/docs/deploy/README.md

The guide still lists Code Reader as the installed name. `BuildSettings.xcconfig` sets it to BS Display Code and specifies the AppIcon asset. The guide also omits the bundled `App/PrivacyInfo.xcprivacy` and the archive-only copy of `ReaderSemantics.framework.dSYM` in `Scripts/build-native.sh`. Update the deployment guide to reflect the tracked bundle and archive configuration.
