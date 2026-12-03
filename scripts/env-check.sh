#!/usr/bin/env bash
# 비밀값 보안·구성 점검. 값은 출력하지 않고 이름·경로·상태만 출력한다. FAIL이 있으면 exit 1.
#   scripts/env-check.sh      (프로젝트 시작 때, 시크릿을 바꾼 뒤, PR 전에)
set -uo pipefail
source "$(dirname "$0")/lib.sh"
fail=0
bad()  { echo "FAIL $*"; fail=1; }
warn() { echo "WARN $*"; }
# GNU(stat -c)를 먼저 쓴다. GNU에서 stat -f는 "파일시스템 정보" 옵션이라 실패하면서도 정보를 stdout에 찍어 값이 깨진다
perm_of() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"; }
SF=$(secret_file)

# 1) git 보호
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || die "git 저장소가 아님"
git ls-files --error-unmatch .env >/dev/null 2>&1 && bad ".env가 git에 추적됨 → git rm --cached .env, 그리고 키 교체"
[[ -f .env ]] && ! git check-ignore -q .env && bad ".env가 .gitignore에 없음"
hist=$(git log --all --format=%h -- .env 2>/dev/null | head -3 | tr '\n' ' ')
[[ -z $hist ]] || bad "과거 커밋에 .env가 있음(${hist% }) → 키 교체(rotate). 히스토리 정리만으로는 부족하다"
[[ -f $HARNESS/models.local.env ]] && ! git check-ignore -q "$HARNESS/models.local.env" && warn ".harness/models.local.env가 .gitignore에 없음"
[[ $(git config core.hooksPath) == .githooks ]] || warn "pre-commit 훅 미설치 → git config core.hooksPath .githooks"

# 2) 시크릿 파일 위치·권한
if [[ -f $SF ]]; then
  perm=$(perm_of "$SF")
  [[ $perm == 600 ]] || bad "시크릿 파일 권한 $perm → chmod 600 $SF"
  if secret_is_external; then
    dperm=$(perm_of "$(dirname "$SF")")
    [[ $dperm == 700 ]] || warn "시크릿 폴더 권한 $dperm → chmod 700 $(dirname "$SF")"
    [[ -f .env ]] && warn "저장소 안 .env도 있음 → 외부 시크릿($SF)이 우선. 쓰지 않으면 지운다"
  else
    warn "시크릿이 저장소 안 .env에 있음(단기 프로젝트 호환) → scripts/init-secrets.sh 로 저장소 밖으로 옮기는 것을 권장"
  fi
elif [[ -n $(secret_keys) ]]; then
  warn "시크릿 파일 없음 → scripts/init-secrets.sh — 기본 위치 $SF"
else
  echo "OK  필수 시크릿 없음(.env.example에 빈 값 키가 없다) — 시크릿 파일 불필요"
fi
while IFS= read -r m; do [[ -n $m ]] && warn "$m"; done < <(secret_deny_warnings)   # ../.secrets/ 등 deny 범위 밖

# 3) 양식(.env.example) 대조
if [[ -f $ENV_SCHEMA ]]; then
  for k in $(secret_keys); do
    v=$(_file_get "$k" "$ENV_SCHEMA"); [[ -z $v ]] || warn ".env.example의 비밀 키 $k 에 값이 있음 → 실제 값이면 지우고 키 교체, 자리표시값이면 비워 둔다"
  done
  check_required_secrets 2>&1 | sed 's/^/WARN /'
  if [[ -f $SF ]]; then
    keys=" $(env_keys | tr '\n' ' ') $OPTIONAL_SECRET_KEYS "
    extra=$(_keys_in "$SF" | while read -r k; do [[ $keys == *" $k "* ]] || printf '%s ' "$k"; done)
    [[ -z $extra ]] || warn "양식에 없는 변수: ${extra% } → .env.example에 추가(비밀이면 빈 값으로)"
  fi
else
  warn ".env.example(양식) 없음 → 비밀 변수를 이름으로 추정한다"
fi

# 4) 추적 중인 파일에 비밀 값이 있는지 (값을 명령줄 인자로 넘기지 않는다)
tmp=$(mktemp); trk=$(mktemp); trap 'rm -f "$tmp" "$trk"' EXIT
secret_values_to "$tmp" || bad "비밀 값 목록을 만들지 못함"
while IFS=$'\t' read -r k v; do
  [[ -n $k ]] || continue
  printf '%s\n' "$v" >"$trk"
  files=$(git grep -lF -f "$trk" 2>/dev/null | head -5 | tr '\n' ' ')
  [[ -z $files ]] || bad "$k 값이 추적 파일에 있음: ${files% }"
done <"$tmp"

# 5) Claude Code 차단 규칙 (사용자가 설정한다. 여기서는 확인만): 시크릿 폴더·.env 읽기 차단. 프로젝트·로컬·전역 설정 중 한 곳에 있으면 된다
while IFS= read -r m; do [[ -n $m ]] && warn "$m"; done < <(claude_deny_gaps)

(( fail )) && echo "결과: FAIL" || echo "결과: OK (WARN은 확인 후 판단)"
exit $fail
