#!/usr/bin/env bash
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(dirname "$SCRIPT_DIR")"

cd "$REPO_ROOT"

echo "=== Building Control Module ==="

mkdir -p dist/move-bitwig

echo "Packaging..."
cp src/module.json dist/move-bitwig/
cp src/ui.js dist/move-bitwig/

cd dist
tar -czvf move-bitwig-module.tar.gz move-bitwig/
cd ..

echo ""
echo "=== Build Complete ==="
echo "Output: dist/move-bitwig/"
echo "Tarball: dist/move-bitwig-module.tar.gz"
echo ""
echo "To install on Move:"
echo "  ./scripts/install.sh"
