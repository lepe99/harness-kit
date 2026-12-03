#!/usr/bin/env bash
# Linux(GNU 도구)에서 키트 테스트를 돌린다. macOS에서 개발할 때 BSD/GNU 차이를 CI 전에 잡는다. Docker가 필요하다.
#   tests/linux.sh [그룹 필터]     예) tests/linux.sh doctor   (코어·팩·experimental 전부: tests/all.sh)
# 키트 폴더를 읽기 전용으로 마운트하고 컨테이너 안 임시 복사본에서 돈다(키트 폴더·호스트에 아무것도 쓰지 않는다).
set -euo pipefail
KIT=$(cd "$(dirname "$0")/.." && pwd -P)
command -v docker >/dev/null || { echo "docker 없음 — Linux 테스트는 CI(ubuntu-latest)에 맡긴다" >&2; exit 2; }
docker run --rm -v "$KIT":/kit:ro "${HK_LINUX_IMAGE:-ubuntu:24.04}" bash -c '
  set -e
  apt-get update -qq >/dev/null
  apt-get install -y -qq git rsync curl jq python3 >/dev/null 2>&1
  rm -rf /tmp/kit && cp -r /kit /tmp/kit && cd /tmp/kit
  rm -rf .harness/models.local.env .harness/metrics
  bash tests/all.sh "$1"' _ "${1:-}"
