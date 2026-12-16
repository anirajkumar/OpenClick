#!/bin/sh
# Tests, then dist/OpenClick-Setup.exe. Needs the .NET 10 SDK (Microsoft's build) and NSIS. Works on macOS and Windows.
set -e
export LC_ALL=en_US.UTF-8   # Homebrew makensis crashes without it
cd "$(dirname "$0")"
dotnet test tests/OpenClick.Tests
rm -rf publish dist && mkdir dist
dotnet publish src/OpenClick -c Release -r win-x64 --self-contained -p:DebugType=none -o publish
makensis installer/OpenClick.nsi
