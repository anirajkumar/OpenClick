#!/bin/sh
# Tests, then dist/OpenClick-Setup-<version>.exe. Needs the .NET 10 SDK (Microsoft's build) and NSIS. Works on macOS and Windows.
set -e
export LC_ALL=en_US.UTF-8   # Homebrew makensis crashes without it
cd "$(dirname "$0")"
dotnet test tests/OpenClick.Tests
# The offline-voice runner (sherpa-onnx-win-x64 2.0.4 from npm, checksum-verified) is kept out of git: copied in when downloaded.
if [ -d third-party-dl/pkg/package ]; then mkdir -p src/OpenClick/runner && cp third-party-dl/pkg/package/*.dll src/OpenClick/runner/; fi
rm -rf publish dist && mkdir dist
dotnet publish src/OpenClick -c Release -r win-x64 --self-contained -p:DebugType=none -o publish
# One place for the version: the project file.
version=$(sed -n 's:.*<Version>\(.*\)</Version>.*:\1:p' src/OpenClick/OpenClick.csproj)
makensis -DVERSION="$version" installer/OpenClick.nsi
