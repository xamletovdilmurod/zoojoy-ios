#!/usr/bin/env bash
# Fetches the prebuilt llama.cpp xcframework the on-device Zoya LLM links against.
# Kept out of git (247 MB). Run once after clone, and in CI before build.
set -e
cd "$(dirname "$0")/.."
mkdir -p Vendor
[ -d Vendor/llama.xcframework ] && { echo "llama.xcframework present"; exit 0; }
URL="https://github.com/ggml-org/llama.cpp/releases/download/b10068/llama-b10068-xcframework.zip"
curl -fL --retry 3 -o Vendor/llama.zip "$URL"
cd Vendor && unzip -q -o llama.zip && mv build-apple/llama.xcframework ./ && rm -rf build-apple llama.zip
echo "llama.xcframework ready"
