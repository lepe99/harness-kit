#!/usr/bin/env bash
# 범용 런타임 검증 (웹이 아닌 프로젝트 포함): 0토큰 래퍼. 메인 세션이 직접 부른다.
#   scripts/verify.sh [인자...]
#   - harness.conf의 VERIFY_CMD가 있으면 그 명령을 실행하고 증거를 남긴다(인자는 VERIFY_CMD 뒤에 그대로 붙인다)
#   - VERIFY_CMD가 비어 있고 START_CMD가 있으면 scripts/smoke.sh 로 넘긴다(웹 서버 스모크, 인자도 그대로. packs/app)
#   - 둘 다 비어 있으면 안내 후 exit 2 (검증 미설정 — 이 단계는 생략한다)
# 결과: .harness/verify/<시각>-<PID>/ — run.log(명령 출력 전체) + summary.md + ${VERIFY_OUT}에 쓴 증거 파일.
#       .harness/verify/latest 는 직전 실행을 가리킨다. 실패·중단으로 끝나도 summary.md와 latest는 갱신된다.
# 보안: VERIFY_CMD는 harness.conf 값만 쓴다(환경변수로 덮어쓸 수 없다). 시크릿을 주입하지 않는다 —
#       자격증명이 필요한 검증은 사람이 scripts/run-local.sh 로 실행하거나 scripts/test.sh --live 를 쓴다.
# 출력: 통과는 한 줄. 실패는 오류 핵심 최대 15줄(lib.sh extract_errors, CHECK_ERR_RE를 지정하면 그 패턴) + .harness/verify/latest/run.log 경로.
#       같은 원인의 실패가 3회 연속이면 [loop-guard] 한 줄이 붙는다(VERIFY 단계).
set -uo pipefail
unset VERIFY_CMD START_CMD BUILD_CMD   # 환경변수 덮어쓰기 차단 (lib.sh도 같은 일을 한다 — 이중 방어)
source "$(dirname "$0")/lib.sh"

if [[ -z ${VERIFY_CMD:-} ]]; then
  if [[ -n ${START_CMD:-} ]]; then
    [[ -x $ROOT/scripts/smoke.sh ]] && exec "$ROOT/scripts/smoke.sh" "$@"
    echo "START_CMD가 있지만 scripts/smoke.sh가 없음 → 키트 install.sh . --pack app (또는 VERIFY_CMD 지정)" >&2; exit 2
  fi
  echo "검증 미설정: harness.conf의 VERIFY_CMD(CLI·라이브러리·인프라·데이터)나 START_CMD(웹 서버)가 비어 있음 — 런타임 검증 단계는 생략한다" >&2
  exit 2
fi

OUT="$HARNESS/verify/$(date +%Y%m%d-%H%M%S)-$$"
mkdir -p "$OUT" || die "결과 폴더를 만들지 못함: $OUT"
export VERIFY_OUT="$OUT"
STARTED_AT=$(date '+%Y-%m-%d %H:%M:%S'); T_START=$(date +%s)
RESULT=""; RUN_SEC=""

# summary.md: PR·리뷰에 붙이는 증거 요약. 비밀 값은 쓰지 않는다(파일 이름·상태·시간만)
write_summary() {
  local sha state f
  if sha=$(git rev-parse --short HEAD 2>/dev/null); then
    # 스테이징·미스테이징·추적 안 된 파일 모두 본다(.harness/verify/는 gitignore라 제외된다)
    if [[ -n $(git status --porcelain 2>/dev/null) ]]; then state="dirty — 커밋 안 된 변경 포함. PR 증거로 쓰려면 커밋 후 다시 실행"
    else state="clean"; fi
    sha="$sha ($state)"
  else sha="(git 커밋 없음)"; fi
  {
    echo "# 런타임 검증 결과"
    echo
    echo "- 시각: $STARTED_AT"
    echo "- 커밋: $sha"
    echo "- 명령: \`VERIFY_CMD\` (harness.conf)"
    echo "- 결과: $RESULT"
    echo "- 소요: $(( $(date +%s) - T_START ))초"
    echo
    echo "## 증거 파일 (이 폴더 기준. cookies.txt는 목록에서 빼며 첨부하지 않는다)"
    for f in "$OUT"/*; do
      f=$(basename "$f"); [[ $f == summary.md || $f == cookies.txt || $f == '*' ]] || echo "- $f"
    done
  } >"$OUT/summary.md"
}
on_exit() {
  local rc=$?
  if [[ -z $RESULT ]]; then
    if (( rc == 130 )); then RESULT="INTERRUPTED"; else RESULT="FAIL"; fi
  fi
  write_summary || echo "summary.md 작성 실패: $OUT" >&2
  ln -sfn "$(basename "$OUT")" "$HARNESS/verify/latest" 2>/dev/null || true   # 상대 경로 링크(저장소를 옮겨도 유지)
  exit $rc
}
trap on_exit EXIT
trap 'exit 130' INT TERM

t0=$(date +%s)
bash -c "$VERIFY_CMD \"\$@\"" -- "$@" >"$OUT/run.log" 2>&1; code=$?   # 인자는 경계 그대로 넘긴다
RUN_SEC=$(( $(date +%s) - t0 ))

if (( code == 0 )); then
  RESULT=PASS
  echo "결과: PASS (${RUN_SEC}초) — 요약: .harness/verify/latest/summary.md"
  "$ROOT/scripts/loop-guard.sh" reset VERIFY 2>/dev/null || true
  exit 0
fi
RESULT=FAIL
echo "결과: FAIL (exit $code, ${RUN_SEC}초)"
lines=$(extract_errors "$OUT/run.log" 15 "${CHECK_ERR_RE:-}")
if [[ -n $lines ]]; then printf '%s\n' "$lines" | sed 's/^/  /'; else echo "  (출력 없음)"; fi
echo "  전체 로그: .harness/verify/latest/run.log"
lg=$(printf '%s\n' "$lines" | "$ROOT/scripts/loop-guard.sh" fail VERIFY 2>/dev/null) || true
[[ -z $lg ]] || echo "  $lg"
exit 1
