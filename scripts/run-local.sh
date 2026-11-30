#!/usr/bin/env bash
# 로컬 앱 실행 래퍼: 시크릿 파일의 값을 이 프로세스(와 그 자식)에만 export하고 명령을 exec한다.
#   scripts/run-local.sh ./gradlew bootRun
#   scripts/run-local.sh ./mvnw spring-boot:run
# 루트에 .env를 복사하지 않는다. 호출한 쉘(메인 에이전트)에는 아무것도 export되지 않는다. 값은 출력하지 않는다.
# 비밀 키가 비어 있으면 키 이름만 알리고 멈춘다(무시하려면 ALLOW_MISSING_SECRETS=1).
set -euo pipefail
CALLER_PWD=$PWD
source "$(dirname "$0")/lib.sh"
[[ $# -gt 0 ]] || { sed -n '2,6p' "$0" >&2; exit 2; }
check_required_secrets || [[ ${ALLOW_MISSING_SECRETS:-} == 1 ]] || exit 1
env_export_all
cd "$CALLER_PWD"
exec "$@"
