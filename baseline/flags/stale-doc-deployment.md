# The deployment guide predates the TestFlight preparation
kind: stale-doc
about: baseline/docs/deploy/README.md

The guide gives the display name as Code Reader, but `BuildSettings.xcconfig` sets `BS Display Code`. It also omits `ASSETCATALOG_COMPILER_APPICON_NAME`, `App/PrivacyInfo.xcprivacy` and the dSYM copy that `Scripts/build-native.sh` does on archive. Ask for a revision of the guide.
