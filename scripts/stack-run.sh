#!/usr/bin/env bash
# 멀티 스택(모노레포) 디스패처: .harness/stacks.conf에 등록된 스택 중 변경된 스택만 검사한다. 0토큰. (bash 3.2 호환)
#   scripts/stack-run.sh <lint|arch|test> [--all]      (ALL=1 환경변수 = --all)
# harness.conf 연결: LINT_CMD="scripts/stack-run.sh lint"  ARCH_CHECK_CMD="scripts/stack-run.sh arch"
#                    TEST_CMD="scripts/stack-run.sh test"  TEST_REPORTS="reports/junit-*.xml"  (reports/는 .gitignore에)
# .harness/stacks.conf 한 줄: <디렉터리>|<lint|arch|test>|<명령>   ("."은 루트, # 주석·빈 줄 무시)
#   앞의 두 | 만 구분자다. 세 번째 칸부터 줄 끝까지 전체가 명령(명령 안의 파이프 | 는 그대로). 명령은 저장소 루트에서 실행한다.
# 변경 감지 — 애매하면 전체 실행(fail-safe):
#   변경 파일 = git diff --name-only --no-renames HEAD + 추적 안 된 파일(gitignore 제외). TEST_REPORTS 산출물은 뺀다.
#   전체 실행: --all·ALL=1 / Git 저장소 아님 / 커밋 없음 / 작업 트리가 깨끗함(커밋 직후·PR 전 클린 검사)
#              / 어떤 스택 디렉터리에도 속하지 않는 비문서 파일이 1건이라도 바뀜(shared/, 루트 package.json, scripts/ 등)
#   스킵: 바뀐 파일이 전부 문서(*.md, docs/**)일 때만. 첫 줄에 "SKIP: ..."을 내고 0 (check.sh·test.sh가 "PASS (스킵)"으로 표시)
#   그 외: 바뀐 파일이 속한 스택 디렉터리(dir/ 경계, 중첩이면 모두)의 명령만 실행. "."(루트) 스택은 모든 비문서 변경에 해당
# 출력: 스택마다 [stack:<디렉터리>] PASS (<초>초) | FAIL (exit N, <초>초). 하나라도 실패하면 1(나머지 스택도 끝까지 실행).
#       등록된 디렉터리가 없으면 1(오타 방지, fail-closed). 잘못된 인자·설정 2 — --all 외의 인자(예: --tests X)는 받지 않는다.
set -uo pipefail
source "$(dirname "$0")/lib.sh"
CONF="$HARNESS/stacks.conf"; CF=.harness/stacks.conf   # CF: 메시지용 상대 경로

usage() { sed -n '2,7p' "$0" >&2; exit 2; }
KIND=${1:-}; [[ $# -gt 0 ]] && shift
case $KIND in lint|arch|test) ;; *) usage ;; esac
ALL_FLAG=${ALL:-0}
for a in "$@"; do
  case $a in
    --all) ALL_FLAG=1 ;;
    *) echo "stack-run: 추가 인자를 받지 않는다: '$a' — 스택마다 러너 문법이 다르다." >&2
       echo "  개별 테스트는 .harness/stacks.conf의 해당 스택 명령을 직접 실행한다(예: ./gradlew -p backend test --tests \"*Foo\")." >&2
       exit 2 ;;
  esac
done
[[ -f $CONF ]] || { echo "stack-run: $CF 없음 — README \"멀티 스택\" 절의 형식으로 만든다" >&2; exit 2; }

# ── stacks.conf 읽기 (연관 배열 없이 인덱스 배열만) ──
ALL_DIRS=()            # 등록된 모든 디렉터리(종류 무관, 중복 제거) — "스택 밖 변경" 판정용
K_DIRS=(); K_CMDS=()   # 이번 종류(KIND)의 줄
trim() { local s=$1; s=${s#"${s%%[![:space:]]*}"}; s=${s%"${s##*[![:space:]]}"}; printf '%s' "$s"; }
n=0; bad=0
while IFS= read -r line || [[ -n $line ]]; do
  n=$((n + 1)); line=${line%$'\r'}
  [[ $line =~ ^[[:space:]]*(#|$) ]] && continue
  if [[ $line != *'|'*'|'* ]]; then echo "stack-run: $CF:$n 형식 오류(<디렉터리>|<종류>|<명령>): $line" >&2; exit 2; fi
  dir=$(trim "${line%%|*}"); rest=${line#*|}
  kind=$(trim "${rest%%|*}"); cmd=$(trim "${rest#*|}")
  dir=${dir%/}; [[ $dir == ./?* ]] && dir=${dir#./}; [[ -n $dir ]] || dir=.
  case $kind in lint|arch|test) ;; *) echo "stack-run: $CF:$n 종류는 lint|arch|test: '$kind'" >&2; exit 2 ;; esac
  [[ -n $cmd ]] || { echo "stack-run: $CF:$n 명령이 비어 있음" >&2; exit 2; }
  case /$dir/ in /../*|*/../*) echo "stack-run: $CF:$n 디렉터리에 .. 를 쓸 수 없음: $dir" >&2; exit 2 ;; esac
  [[ $dir == /* ]] && { echo "stack-run: $CF:$n 디렉터리는 저장소 루트 기준 상대 경로: $dir" >&2; exit 2; }
  if [[ ! -d $ROOT/$dir ]]; then echo "stack-run: $CF:$n 등록된 디렉터리가 없음: $dir (오타이거나 제거된 스택이면 그 줄을 지운다)" >&2; bad=1; continue; fi
  seen=0; for d in ${ALL_DIRS[@]+"${ALL_DIRS[@]}"}; do [[ $d == "$dir" ]] && seen=1; done
  (( seen )) || ALL_DIRS+=("$dir")
  if [[ $kind == "$KIND" ]]; then K_DIRS+=("$dir"); K_CMDS+=("$cmd"); fi
done <"$CONF"
(( bad == 0 )) || exit 1
(( ${#ALL_DIRS[@]} )) || { echo "stack-run: ${CF}에 등록된 스택이 없음" >&2; exit 2; }

# in_dir <파일> <디렉터리>: dir/ 경계로 속하는가("."은 전부)
in_dir() { [[ $2 == . || $1 == "$2"/* ]]; }
is_doc() { [[ $1 == *.[mM][dD] || $1 == docs/* ]]; }
is_report() {   # TEST_REPORTS 패턴(공백 구분 glob)에 맞는 산출물. 파일시스템 확장을 끄고 패턴 자체로 비교한다
  local p rc=1      # (켜 두면 reports/junit-*.xml이 지금 있는 파일 이름으로 바뀌어, 삭제된 리포트를 "스택 밖 변경"으로 본다)
  set -f
  for p in ${TEST_REPORTS:-}; do
    if [[ $1 == $p ]]; then rc=0; break; fi   # 패턴 매칭 의도(따옴표 없음)
  done
  set +f
  return $rc
}

# ── 실행할 스택 고르기 ──
RUN_ALL=""; TARGET=()
if [[ $ALL_FLAG == 1 ]]; then RUN_ALL="--all"
elif ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then RUN_ALL="Git 저장소 아님"
elif ! git rev-parse -q --verify HEAD >/dev/null; then RUN_ALL="커밋 없음"
else
  changed=$( { git -c core.quotePath=false diff --name-only --no-renames --relative HEAD -- \
               && git -c core.quotePath=false ls-files --others --exclude-standard; } ) \
    || { echo "stack-run: 변경 파일 목록을 읽지 못함 → 전체 실행" >&2; changed=""; RUN_ALL="git 오류"; }
  if [[ -z $RUN_ALL ]]; then
    real=0; nondoc=0; outside=""; hit=()   # real: TEST_REPORTS 산출물을 뺀 변경 수
    while IFS= read -r f; do
      [[ -n $f ]] || continue
      is_report "$f" && continue
      real=$((real + 1))
      is_doc "$f" && continue
      nondoc=$((nondoc + 1)); m=0
      for d in "${ALL_DIRS[@]}"; do
        if in_dir "$f" "$d"; then
          m=1; seen=0; for h in ${hit[@]+"${hit[@]}"}; do [[ $h == "$d" ]] && seen=1; done
          (( seen )) || hit+=("$d")
        fi
      done
      (( m )) || { outside=$f; break; }
    done <<<"$changed"
    if (( real == 0 )); then RUN_ALL="작업 트리가 깨끗함(전체 검사)"   # 변경 없음 또는 리포트 산출물뿐
    elif [[ -n $outside ]]; then RUN_ALL="스택 밖 변경: $outside"
    elif (( nondoc == 0 )); then echo "SKIP: 문서만 변경되어 스택 검사 생략"; exit 0
    else TARGET=("${hit[@]}"); fi
  fi
fi

# ── 실행 ──
SEL_D=(); SEL_C=()
for ((i = 0; i < ${#K_DIRS[@]}; i++)); do
  if [[ -n $RUN_ALL ]]; then SEL_D+=("${K_DIRS[$i]}"); SEL_C+=("${K_CMDS[$i]}"); continue; fi
  for t in "${TARGET[@]}"; do
    if [[ ${K_DIRS[$i]} == "$t" ]]; then SEL_D+=("${K_DIRS[$i]}"); SEL_C+=("${K_CMDS[$i]}"); break; fi
  done
done
if (( ${#SEL_D[@]} == 0 )); then
  if [[ -n $RUN_ALL ]]; then echo "SKIP: 등록된 $KIND 스택 없음 (.harness/stacks.conf)"
  else echo "SKIP: 변경된 스택(${TARGET[*]})에 $KIND 명령 없음"; fi
  exit 0
fi
if [[ -n $RUN_ALL ]]; then echo "[stack-run] $KIND: 전체 ${#SEL_D[@]}개 — $RUN_ALL"
else echo "[stack-run] $KIND: 변경된 스택 ${SEL_D[*]}"; fi

FAIL=0
for ((i = 0; i < ${#SEL_D[@]}; i++)); do
  d=${SEL_D[$i]}; t0=$(date +%s)
  echo "== [stack:$d] ${SEL_C[$i]}"
  bash -c "${SEL_C[$i]}" 2>&1; code=$?
  sec=$(( $(date +%s) - t0 ))
  if (( code == 0 )); then echo "[stack:$d] PASS (${sec}초)"
  else echo "[stack:$d] FAIL (exit $code, ${sec}초)"; FAIL=1; fi
done
exit $FAIL
