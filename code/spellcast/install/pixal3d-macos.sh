#!/usr/bin/env bash
# Run in the Pixal3D venv, with its Python interpreter.
set -euo pipefail
python="$1"
src="$PWD/engine"
revision=0be9e69a729432323dfb60a418801e5e9e7a1437
upstream=https://github.com/P0u4a/Pixal3D-mac.git
xcrun metal --version >/dev/null || { echo "Install Xcode and its Metal Toolchain."; exit 1; }
if [ ! -d "$src/.git" ]; then
    git init -q "$src"
fi
if ! git -C "$src" cat-file -e "$revision^{commit}" 2>/dev/null; then
    git -C "$src" fetch --depth 1 "$upstream" "$revision"
fi
git -C "$src" checkout -q --detach "$revision"
# NATTEN's metadata imports torch during the build. Install it after PyTorch.
# Use Spellcast3D's tested Transformers version for its BiRefNet checkpoint.
sed -E '/^(natten|scipy|transformers|huggingface-hub)==/d' "$src/requirements-mac.txt" > requirements-macos.txt
grep -E '^(scipy|transformers|huggingface_hub)==' "$(dirname "$0")/constraints-pixal3d.txt" >> requirements-macos.txt
"$python" -m pip install -r requirements-macos.txt 'setuptools<82' wheel ninja
"$python" -m pip install --no-build-isolation natten==0.21.0
for pkg in mtlmesh mtlgemm mtlbvh mtldiffrast o_voxel natten-mps; do
    "$python" -m pip install --no-build-isolation "$src/extern/$pkg"
done
"$python" -c 'import torch, cumesh, flex_gemm, mtlbvh, mtldiffrast, o_voxel, natten_mps; assert torch.backends.mps.is_available()'
