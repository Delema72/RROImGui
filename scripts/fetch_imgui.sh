#!/bin/bash
set -e
if [ -d src/imgui ]; then echo "imgui already present"; exit 0; fi
curl -L https://github.com/ocornut/imgui/archive/refs/tags/v1.90.9.tar.gz -o /tmp/imgui.tgz
tar -xzf /tmp/imgui.tgz -C /tmp
mkdir -p src/imgui
cp -r /tmp/imgui-1.90.9/* src/imgui/
rm -rf src/imgui/examples src/imgui/docs src/imgui/misc/cpp
echo "imgui fetched"