#!/bin/bash
# `npm run test:linux` — run `npm run test:host` in a Debian/mawk container (--init: npm as PID 1 would leave reaped workers as zombies). No silent skip: no Docker = FAIL unless ORANGEKIT_SKIP_LINUX=1.
if [ "${ORANGEKIT_SKIP_LINUX:-}" = 1 ]; then echo "SKIP Linux lane skipped (ORANGEKIT_SKIP_LINUX=1) — Linux unverified"; exit 0; fi
docker info >/dev/null 2>&1 || { echo "FAIL Linux unverified — Docker is required; to skip on purpose, set ORANGEKIT_SKIP_LINUX=1" >&2; exit 1; }
cd "$(dirname "$0")/../../.." || exit 1
img=$(docker build -q scripts/fixtures/linux) || exit 1
COPYFILE_DISABLE=1 tar --exclude=./node_modules --exclude=./.git --exclude=./.claude --exclude=./.orangekit -cf - . | docker run --rm -i --init --network none "$img" bash -c \
  'mkdir -p /tmp/h && cd /tmp/h && tar xf - --no-same-owner --warning=no-unknown-keyword && git init -q && git add -A >/dev/null && git -c user.email=a@b -c user.name=a commit -qm s >/dev/null && npm run test:host'
