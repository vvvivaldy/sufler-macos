#!/usr/bin/env bash
# Build the native dependencies at a fixed revision. No global installation.
set -euo pipefail
cd "$(dirname "$0")/.."
rev=39021c5372df3d311c9968583c60331e03ab097b
mkdir -p .vendor
./script/prepare-aec.sh
if [[ -f .vendor/libtinyasr.a && -f .vendor/ru.tzf && -f .vendor/vad.onnx && "$(cat .vendor/revision 2>/dev/null || true)" == "$rev" ]]; then exit 0; fi
command -v cargo >/dev/null || { echo 'Install Rust (cargo, edition 2024) first.' >&2; exit 1; }
d=".vendor/tinyasr-$rev"
if [[ ! -d "$d/.git" ]]; then
    git init -q "$d"
    git -C "$d" remote add origin https://github.com/dkaraush/tinyasr.git
fi
git -C "$d" config remote.origin.promisor true
git -C "$d" config remote.origin.partialclonefilter blob:none
git -C "$d" sparse-checkout set --no-cone '/src/' '/include/' '/Cargo.toml' '/LICENSE' '/models/en-ru-uk.tzf.gz' '/models/silero_vad.onnx.gz'
git -C "$d" fetch --filter=blob:none --depth 1 origin "$rev"
git -C "$d" checkout -q --detach "$rev"
cmp "$d/include/tinyasr.h" Sources/CTinyASR/include/tinyasr.h
(
    cd "$d"
    shasum -a 256 -c <<'HASH'
5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53  models/en-ru-uk.tzf.gz
4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13  models/silero_vad.onnx.gz
HASH
    cargo build --offline --release --features c-api --target-dir target
)
cp "$d/target/release/libtinyasr.a" .vendor/
gzip -dc "$d/models/en-ru-uk.tzf.gz" > .vendor/ru.tzf
gzip -dc "$d/models/silero_vad.onnx.gz" > .vendor/vad.onnx
echo "$rev" > .vendor/revision
