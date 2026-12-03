#!/usr/bin/env bash
# AWS SSM Parameter Store에서 시크릿을 내려받아 저장소 밖 시크릿 파일에 쓴다(장기·팀 프로젝트용). 값을 출력하지 않는다.
#   scripts/pull-secrets.sh [SSM 경로]     기본 경로: $SSM_PATH 또는 /dev/<repo>/ → ~/.config/harness/secrets/<repo>.env (--home은 예전 옵션, 무시)
# 파라미터 이름의 마지막 부분이 키가 된다(/dev/app/API_KEY → API_KEY). SecureString은 복호화해서 받는다.
# 기존 파일에만 있는 키는 유지하고, SSM에 있는 키는 SSM 값으로 바꾼다. 임시 파일에 쓴 뒤 mv(부분 작성 없음).
# 필요: aws CLI + 인증(aws sso login / 프로파일 등. AWS_PROFILE·AWS_REGION을 그대로 따른다).
set -euo pipefail
source "$(dirname "$0")/lib.sh"

P=""
for a in "$@"; do case $a in --home) ;; -*) sed -n '2,5p' "$0" >&2; exit 2 ;; *) P=$a ;; esac; done
P=${P:-${SSM_PATH:-/dev/$(repo_name)/}}
[[ $P == /* ]] || die "SSM 경로는 /로 시작: $P"
[[ $P == */ ]] || P="$P/"

command -v aws >/dev/null || die "aws CLI 없음 → 설치 후 인증하거나, 수동으로 scripts/init-secrets.sh 를 쓴다"
aws sts get-caller-identity >/dev/null 2>&1 || die "AWS 인증 실패 → aws sso login (또는 AWS_PROFILE 확인) 후 다시"

F=$(secret_target)
case $F in "$ROOT"/*) die "시크릿 파일이 저장소 안($F)을 가리킴 — 저장소 밖 경로를 쓴다" ;; esac
D=$(dirname "$F"); mkdir -p "$D"; chmod 700 "$D"

TMP=$(mktemp "$D/.pull.XXXXXX"); RAW=$(mktemp); trap 'rm -f "$TMP" "$RAW"' EXIT
chmod 600 "$TMP" "$RAW"
# 이름<TAB>값 한 줄씩. jq가 있으면 여러 줄 값을 걸러 내고(이름만 MULTILINE 표시), 없으면 text 출력 + 경로 접두사 검사
if command -v jq >/dev/null; then
  aws ssm get-parameters-by-path --path "$P" --recursive --with-decryption --output json 2>/dev/null \
    | jq -r '.Parameters[] | if (.Value | test("[\\n\\r]")) then "\(.Name)\tMULTILINE" else "\(.Name)\t=\(.Value)" end' >"$RAW" \
    || die "SSM 조회 실패: $P (권한 ssm:GetParametersByPath, kms:Decrypt 확인)"
else
  aws ssm get-parameters-by-path --path "$P" --recursive --with-decryption \
    --query 'Parameters[].[Name,Value]' --output text 2>/dev/null | awk 'BEGIN { FS = OFS = "\t" } NF > 1 { $2 = "=" $2 } { print }' >"$RAW" \
    || die "SSM 조회 실패: $P (권한 ssm:GetParametersByPath, kms:Decrypt 확인)"
fi
[[ -s $RAW ]] || die "SSM 경로에 파라미터가 없음: $P"

# 새 값 → 임시 파일. 경로 밖 줄(여러 줄 값의 잔여)·변수 규칙 위반·여러 줄 값은 건너뛴다(이름만 알림, 값은 출력 안 함)
pulled=""; skipped=""; quoted=""; orphan=0
while IFS=$'\t' read -r name value; do
  [[ $name == "$P"* ]] || { orphan=1; continue; }
  k=${name##*/}
  if [[ ! $k =~ ^[A-Za-z_][A-Za-z0-9_]*$ || $value != =* ]]; then skipped="$skipped ${name#$P}"; continue; fi
  value=${value#=}
  # 공백·#·따옴표가 있으면 감싼다(lib.sh의 파서가 인라인 주석으로 자르지 않게)
  case $value in
    *[[:space:]#\"\']*) if [[ $value != *"'"* ]]; then value="'$value'"
                       elif [[ $value != *'"'* ]]; then value="\"$value\""
                       else quoted="$quoted ${name#$P}"; continue; fi ;;
  esac
  printf '%s=%s\n' "$k" "$value" >>"$TMP"; pulled="$pulled $k"
done <"$RAW"
[[ -n $pulled ]] || die "쓸 수 있는 키가 없음"
# 기존 파일에만 있는 키 유지
kept=""
if [[ -f $F ]]; then
  for k in $(_keys_in "$F"); do
    [[ " $pulled " == *" $k "* ]] && continue
    grep -E "^[[:space:]]*(export[[:space:]]+)?$k[[:space:]]*=" "$F" | tail -1 >>"$TMP"; kept="$kept $k"
  done
fi
mv "$TMP" "$F"; chmod 600 "$F"
echo "SSM $P → $F"
echo "받은 키:$pulled"
[[ -z $kept ]] || echo "유지한 키(SSM에 없음):$kept"
[[ -z $skipped ]] || echo "건너뛴 이름(변수 규칙 위반·여러 줄 값):$skipped"
[[ -z $quoted ]] || echo "건너뛴 이름(값에 ' 와 \" 가 함께 있어 안전하게 감쌀 수 없음 → 두 따옴표 중 하나를 쓰지 않는 값으로 SSM을 바꾼다):$quoted"
(( ! orphan )) || echo "경고: 해석할 수 없는 줄이 있었음(여러 줄 값으로 추정, jq를 설치하면 정확히 거른다)"
check_required_secrets || true
