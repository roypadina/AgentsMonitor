#!/bin/sh
# Publishes the Windows app into an empty folder: self-contained win-x64, ready for install/install.ps1 -From.
set -eu
[ $# -eq 1 ] || { echo "usage: build.sh <out folder>" >&2; exit 2; }
out=$1
# Files of an earlier build left in the folder would be installed with this one.
[ -z "$(ls -A "$out" 2>/dev/null)" ] || { echo "build.sh: $out is not empty" >&2; exit 1; }
mkdir -p "$out"
out=$(cd "$out" && pwd)

dotnet=/usr/local/share/dotnet/dotnet
[ -x "$dotnet" ] || dotnet=dotnet
# From here so that global.json picks the SDK.
cd "$(dirname "$0")"
"$dotnet" publish src/App/App.csproj -c Release -r win-x64 --self-contained -p:DebugType=none -p:DebugSymbols=false \
    -m:1 --disable-build-servers -v q -o "$out"
# Packages bring debug files of their own.
find "$out" -name '*.pdb' -delete

if command -v sha256sum >/dev/null; then sha256sum "$out/AgentsMonitor.exe"; else shasum -a 256 "$out/AgentsMonitor.exe"; fi
