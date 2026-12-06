# Xcode 27.2 rejected the build dry-run option
kind: command-failed
about: BSDisplayCode.xcodeproj

On `47cde7e`, both the simulator and device invocations of `xcodebuild -dry-run build` exited 64 because this Xcode no longer supports `-dry-run`. The corresponding `-showBuildSettings` invocations succeeded. See the [deployment runbook](../docs/deploy/README.md#deploying-and-rolling-back) for what was checked.
