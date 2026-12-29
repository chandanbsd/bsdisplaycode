# Two C# chapters quote code that has changed
kind: stale-doc
about: baseline/docs/course/07-download-what-a-workspace-needs.md

The download chapter quotes the old `Restore` and `PackageStore.Resolve`, which now chooses versions in rounds from the direct references. The [library code chapter](../docs/course/08-read-library-code.md) quotes older calls of `ExternalSource.Open` and `SourceLink.Download`, and does not say that symbols and downloaded source must match the assembly's build and the hash the compiler recorded.
Update both in a documentation run for the C# fixes.
