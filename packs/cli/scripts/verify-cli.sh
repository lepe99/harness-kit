#!/usr/bin/env bash
# CLI·TUI·라이브러리 런타임 검증 템플릿 (packs/cli). harness.conf: VERIFY_CMD="scripts/verify-cli.sh"
#   scripts/verify.sh               증거 규약(summary.md·latest)과 함께 실행 — 평소에는 이것을 쓴다
#   scripts/verify-cli.sh [이름...]  사례 일부만 (verify.sh 인자도 그대로 넘어온다)
# 사례마다 임시 작업 디렉터리(mktemp -d, 끝나면 자동 삭제)에서 명령을 실행하고 종료 코드·stdout·stderr를 ${VERIFY_OUT}에 남긴다:
#   <이름>.exit · <이름>.stdout · <이름>.stderr
# 기대값: 종료 코드는 사례 정의에, 출력 스냅샷은 tests/cli-snapshots/<이름>.stdout 이 있으면 비교한다(없으면 비교하지 않음).
#   스냅샷 갱신: UPDATE_SNAPSHOTS=1 scripts/verify-cli.sh  → 결과를 검토한 뒤 커밋한다
# 시크릿은 주입되지 않는다. 사례는 외부 네트워크·실제 계정에 기대지 않게 만든다(그런 검증은 scripts/test.sh --live).
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
SNAP="$ROOT/tests/cli-snapshots"
if [[ -z ${VERIFY_OUT:-} ]]; then VERIFY_OUT=$(mktemp -d "${TMPDIR:-/tmp}/verify-cli.XXXXXX"); echo "(VERIFY_OUT 없음 → $VERIFY_OUT)"; fi

# ── 사례 정의: "이름|기대 종료 코드|명령" (명령은 임시 작업 디렉터리에서 bash -c 로 실행. ${ROOT}·${BIN} 사용 가능) ──
# 프로젝트에 맞게 채운다. 비어 있으면 실패한다(검증 없이 통과하지 않게).
BIN=${CLI_BIN:-"$ROOT/<빌드 산출물 경로, 예: build/install/app/bin/app 또는 dist/cli.js>"}
CASES=(
  # "version|0|\"$BIN\" --version"
  # "help|0|\"$BIN\" --help"
  # "unknown-flag|2|\"$BIN\" --no-such-flag"
  # "convert-sample|0|cp \"$ROOT/tests/fixtures/sample.csv\" . && \"$BIN\" convert sample.csv -o out.json && cat out.json"
  # 라이브러리: "example-basic|0|node \"$ROOT/examples/basic.mjs\""  /  "example-py|0|python \"$ROOT/examples/basic.py\""
)
# 속성 기반 테스트(jqwik·fast-check·Hypothesis)는 TEST_CMD에서 돈다. 여기서는 실제 바이너리·예제의 입출력 계약만 본다.

(( ${#CASES[@]} )) || { echo "FAIL: 사례가 없음 — scripts/verify-cli.sh의 CASES를 채운다"; exit 1; }
mkdir -p "$VERIFY_OUT"
WORK=""; trap '[[ -n $WORK ]] && rm -rf "$WORK"' EXIT

fail=0; ran=0
for c in "${CASES[@]}"; do
  name=${c%%|*}; rest=${c#*|}; want=${rest%%|*}; cmd=${rest#*|}
  if [[ $# -gt 0 ]]; then sel=0; for a in "$@"; do [[ $a == "$name" ]] && sel=1; done; (( sel )) || continue; fi
  ran=$((ran + 1))
  [[ -n $WORK ]] && rm -rf "$WORK"
  WORK=$(mktemp -d "${TMPDIR:-/tmp}/verify-cli-work.XXXXXX") || { echo "FAIL $name: 임시 디렉터리 생성 실패"; fail=1; continue; }
  (cd "$WORK" && BIN="$BIN" ROOT="$ROOT" bash -c "$cmd") >"$VERIFY_OUT/$name.stdout" 2>"$VERIFY_OUT/$name.stderr" </dev/null
  got=$?; echo "$got" >"$VERIFY_OUT/$name.exit"
  msg=""
  [[ $got == "$want" ]] || msg="종료 코드 $got (기대 $want)"
  if [[ -z $msg && -f $SNAP/$name.stdout ]]; then
    if [[ ${UPDATE_SNAPSHOTS:-} == 1 ]]; then cp "$VERIFY_OUT/$name.stdout" "$SNAP/$name.stdout"
    elif ! diff -u "$SNAP/$name.stdout" "$VERIFY_OUT/$name.stdout" >"$VERIFY_OUT/$name.diff"; then msg="stdout이 스냅샷과 다름 ($name.diff)"
    else rm -f "$VERIFY_OUT/$name.diff"; fi
  elif [[ -z $msg && ${UPDATE_SNAPSHOTS:-} == 1 ]]; then mkdir -p "$SNAP" && cp "$VERIFY_OUT/$name.stdout" "$SNAP/$name.stdout"
  fi
  if [[ -z $msg ]]; then echo "PASS $name"
  else echo "FAIL $name: $msg"; head -5 "$VERIFY_OUT/$name.stderr" | sed 's/^/  stderr: /'; fail=1; fi
done
(( ran )) || { echo "FAIL: 고른 사례가 없음: $*"; exit 1; }
exit $fail
