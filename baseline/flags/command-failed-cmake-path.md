# CMake was missing from the default build PATH
kind: command-failed
about: Scripts/build-native.sh

On `47cde7e`, `cmake --version` exited 127 with the build script's PATH. CMake 4.5.1 was available by absolute executable path. Supply CMake on PATH or set `CMAKE_BIN` when building on this Mac.
