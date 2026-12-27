#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
rev=4252234fc2101396d30820ada8c9fc28050cc697
if [[ -f .vendor/aec3/src/api/echo_control.h && -f .vendor/libsufler_aec.a && "$(cat .vendor/aec-revision 2>/dev/null || true)" == "$rev" ]]; then exit 0; fi
if [[ ! -d .vendor/aec3/.git ]]; then
    git init -q .vendor/aec3
    git -C .vendor/aec3 remote add origin https://github.com/Enaium/webrtc-aec3.git
fi
if [[ "$(git -C .vendor/aec3 rev-parse --verify HEAD 2>/dev/null || true)" != "$rev" ]]; then
    git -C .vendor/aec3 fetch --depth 1 origin "$rev"
    git -C .vendor/aec3 checkout -q --detach "$rev"
fi
mkdir -p .vendor/aec3/obj
cd .vendor/aec3
/usr/bin/make -j4 -f ../../script/aec.mk
echo "$rev" > ../aec-revision
