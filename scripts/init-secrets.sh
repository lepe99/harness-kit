#!/usr/bin/env bash
# 시크릿 파일 양식을 저장소 밖에 만든다(수동 세팅용). 값은 사용자가 직접 채운다. 값을 출력하지 않는다.
#   scripts/init-secrets.sh          ../.secrets/<repo>.env  (디렉터리 700, 파일 600)
#   scripts/init-secrets.sh --home   ~/.config/harness/secrets/<repo>.env
# .env.example에서 값이 빈 키(+ "# @secret" 표시 키)를 "KEY=" 줄로 쓴다. 파일이 이미 있으면 덮어쓰지 않고 빠진 키만 덧붙인다.
# 위치를 직접 정하려면 HARNESS_SECRET_FILE=<경로>.
set -euo pipefail
source "$(dirname "$0")/lib.sh"

case ${1:-} in --home|"") ;; *) sed -n '2,6p' "$0" >&2; exit 2 ;; esac
[[ -f $ENV_SCHEMA ]] || die ".env.example(양식)이 없음"
F=$(secret_target "${1:-}")
case $F in "$ROOT"/*) die "시크릿 파일이 저장소 안($F)을 가리킴 — 저장소 밖 경로를 쓴다" ;; esac
D=$(dirname "$F")
mkdir -p "$D"; chmod 700 "$D"
[[ -f $F ]] || { ( umask 077; : >"$F" ); echo "생성: $F"; }
chmod 600 "$F"

added=""
for k in $(secret_keys); do
  if ! _keys_in "$F" | grep -qxF "$k"; then
    [[ -s $F && -n $(tail -c1 "$F") ]] && echo >>"$F"   # 마지막 줄 개행 보정
    printf '%s=\n' "$k" >>"$F"; added="$added $k"
  fi
done
if [[ -n $added ]]; then echo "추가한 키:$added"; else echo "빠진 키 없음"; fi
echo "→ 값은 편집기로 직접 채운다: $F  (에이전트에게 값을 보여 주지 않는다)"
check_required_secrets 2>/dev/null || echo "(아직 빈 키가 있음 — scripts/env-check.sh로 확인)"
