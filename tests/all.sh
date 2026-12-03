#!/usr/bin/env bash
# 코어 · 팩 · experimental 테스트를 차례로 돌린다. 하나라도 실패하면 exit 1.
#   /bin/bash tests/all.sh [그룹 이름 필터]
KIT=$(cd "$(dirname "$0")/.." && pwd -P) || exit 1
rc=0
for s in tests/smoke-kit.sh packs/tests/smoke-packs.sh experimental/tests/smoke-experimental.sh; do
  echo "# ===== $s"
  "${BASH:-bash}" "$KIT/$s" "${1:-}" || rc=1
done
exit $rc
