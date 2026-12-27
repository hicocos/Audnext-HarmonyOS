#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
source_dir=entry/src/main/cpp
mkdir -p .cache/tests
"${CXX:-c++}" -std=c++17 -O2 -Wall -Wextra -Werror -pthread -I"$source_dir" \
  "$source_dir/Effects.cpp" "$source_dir/Pcm.cpp" tests/native/effects.cpp -o .cache/tests/effects
.cache/tests/effects
