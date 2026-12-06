#!/usr/bin/env bash
# harness-kit 설치기 (bash 3.2 호환). 키트 저장소 자체 파일이라 프로젝트에는 복사되지 않는다.
#   ./harness-kit/install.sh <대상 프로젝트 경로> [--pack app|monorepo|cli|ui|infra]... [--update] [--non-interactive] [--dry-run] [--write-stacks]
#                            [--main <벤더>] [--review <슬롯>] [--orch <이름>]
#     --pack <이름>       팩 추가(여러 번 지정 가능): app(웹 서버 스모크 smoke.sh) | monorepo(stack-run.sh) | cli | ui(+app) | infra
#                         app은 START_CMD를 감지하면, monorepo는 stacks.conf를 만들면 자동으로 함께 설치한다
#     --update            설치된 프로젝트의 키트 소유 파일(scripts/·.githooks/·.harness/HARNESS.md·TROUBLESHOOTING.md·VERSION·기본 템플릿,
#                         설치된 팩의 scripts/ — smoke.d/ 제외)만 갱신.
#                         바뀐 파일은 .harness/.bak/<시각>/<경로>에 백업
#     --non-interactive   질문하지 않는다. 대상 폴더 밖에는 아무것도 만들지 않는다(CI·자동화용)
#     --dry-run           대상 폴더와 시크릿 폴더를 바꾸지 않고 할 일만 출력한다
#     --write-stacks      모노레포로 감지되면 묻지 않고 .harness/stacks.conf를 만들고 harness.conf에 연결한다(대화형이면 확인 후 만든다)
#     --main·--review·--orch  개인 설정(.harness/models.local.env)을 scripts/configure.sh로 함께 만든다(--update와는 함께 쓰지 않는다)
# 지키는 것: 기존 파일(AGENTS.md·harness.conf·.harness/NEXT.md·models.env·.env.example·.claude/settings.json·scripts/smoke.d/)과
#            기존 Git 훅(core.hooksPath·.git/hooks/)은 덮어쓰거나 끄지 않는다. 여러 번 실행해도 결과가 같다.
#            키트의 experimental/(Jev·--auto·paseo 등)은 설치하지 않는다 — 필요하면 experimental/README.md대로 직접 복사한다.
set -uo pipefail

KIT=$(cd "$(dirname "$0")" && pwd -P) || exit 1
die()   { echo "오류: $*" >&2; exit 1; }
usage() { sed -n '3,12p' "$0" >&2; exit 2; }
NL='
'
TAB=$'\t'

# 프로젝트로 복사하지 않는 키트 루트 항목(키트 안내문·설치기·자체 테스트·CI)
EXCL_TOP="README.md CHANGELOG.md LICENSE CONTRIBUTING.md install.sh .gitignore packs experimental tests examples guides .github .git"
# 키트 폴더에서 스크립트를 돌려 생긴 실행 산출물·개인 파일(키트 .gitignore와 같은 목록). 시크릿·개인 설정이 프로젝트로 넘어가지 않게 복사하지 않는다
RUNTIME_EX=".env .env.* .harness/models.local.env .harness/metrics .harness/check.log .harness/test.log .harness/smoke .harness/verify .harness/stacks.conf .harness/reviews/.pending .harness/reviews/.logs .harness/reviews/*.md .harness/reviews/done/*.md .harness/.bak .harness/.gate reports"
# 예전 버전에 있다가 없어진 키트 파일 (--update 때 .harness/.bak/<시각>/<경로>로 옮긴다)
REMOVED_FILES="scripts/neon.sh scripts/probe.sh .claude/agents/runner.md .claude/agents/researcher.md"
# v4.5.0에 코어에서 experimental/로 옮긴 파일 (--update는 지우지 않고 안내만 한다 — 쓰고 있을 수 있다)
MOVED_EXPERIMENTAL="scripts/decide.sh scripts/gate-commit.sh scripts/gate-questions.json scripts/metrics.sh scripts/pull-secrets.sh scripts/orch.d/paseo.sh"
# .gitignore에 있어야 하는 줄
IGNORE_LINES='.env
.env.*
!.env.example
.harness/reviews/
.harness/smoke/
.harness/verify/
.harness/metrics/
.harness/test.log
.harness/check.log
.harness/models.local.env
.harness/.bak/
.harness/.gate/
.DS_Store'

# ── 인자 ──────────────────────────────────────────────────────────
TARGET=""; PACKS=""; UPDATE=0; NONINT=0; DRY=0; WRITE_STACKS=0; CFG_ARGS=(); CFG_ORCH=0
add_pack() {
  case $1 in app|monorepo|ui|infra|cli) ;; *) echo "오류: 모르는 팩 '$1' (app | monorepo | cli | ui | infra)" >&2; exit 2 ;; esac
  [[ $1 == ui ]] && add_pack app   # ui의 smoke.d 시나리오는 app의 smoke.sh가 돌린다
  case " $PACKS " in *" $1 "*) ;; *) PACKS="${PACKS:+$PACKS }$1" ;; esac
}
while (( $# )); do
  case $1 in
    --pack)   [[ $# -ge 2 ]] || usage; add_pack "$2"; shift ;;
    --pack=*) add_pack "${1#--pack=}" ;;
    --update) UPDATE=1 ;;
    --non-interactive) NONINT=1 ;;
    --dry-run) DRY=1 ;;
    --write-stacks) WRITE_STACKS=1 ;;
    --main|--review|--orch) [[ $# -ge 2 && -n $2 ]] || usage; CFG_ARGS+=("$1" "$2"); [[ $1 == --orch ]] && CFG_ORCH=1; shift ;;
    --main=*|--review=*|--orch=*) CFG_ARGS+=("${1%%=*}" "${1#*=}"); [[ $1 == --orch=* ]] && CFG_ORCH=1 ;;
    -h|--help) sed -n '3,14p' "$0"; exit 0 ;;
    -*) echo "오류: 모르는 옵션 '$1'" >&2; usage ;;
    *)  [[ -z $TARGET ]] || { echo "오류: 대상 경로는 하나만 준다" >&2; usage; }; TARGET=$1 ;;
  esac
  shift
done

# ── 1. 대상 검증 ──────────────────────────────────────────────────
[[ -n $TARGET ]] || usage
if (( UPDATE )) && [[ ${#CFG_ARGS[@]} -gt 0 ]]; then
  echo "오류: --update와 설정 옵션(--main·--review·--orch)은 함께 쓸 수 없음 — 설정 변경은 scripts/configure.sh 사용" >&2; exit 2
fi
[[ -d $TARGET ]] || die "대상 디렉터리가 없음: $TARGET"
T=$(cd "$TARGET" && pwd -P) || die "대상 디렉터리에 들어갈 수 없음: $TARGET"
case "$T/" in "$KIT/"*) die "대상이 키트 폴더 자신이거나 그 안이다: $T" ;; esac
KIT_INSIDE=0; case "$KIT/" in "$T/"*) KIT_INSIDE=1 ;; esac
command -v rsync >/dev/null || die "rsync가 필요하다 (macOS는 기본 포함. Debian/Ubuntu: sudo apt-get install rsync)"
for p in $PACKS; do [[ -d $KIT/packs/$p ]] || die "키트에 팩 폴더가 없음: packs/$p"; done
# 개인 설정 옵션은 아무것도 바꾸기 전에 검증한다(키트의 configure.sh를 대상 기준 dry-run으로. 키트 폴더의 개인 설정은 읽지 않는다)
if [[ ${#CFG_ARGS[@]} -gt 0 ]]; then
  CFG_PREVIEW=$("$KIT/scripts/configure.sh" --root "$T" --dry-run --no-doctor "${CFG_ARGS[@]}" 2>&1) \
    || { printf '%s\n' "$CFG_PREVIEW" >&2; exit 2; }
fi

INTERACTIVE=0
(( ! NONINT && ! DRY )) && [[ -t 0 && -t 1 ]] && INTERACTIVE=1

had() { if [[ -e $T/$1 ]]; then echo 1; else echo 0; fi; }
HAD_CONF=$(had harness.conf)
HAD_CLAUDE_SETTINGS=$(had .claude/settings.json)
HAD_CODEX_HOOKS=$(had .codex/hooks.json)
HAD_POST_COMMIT=$(had .githooks/post-commit)
HAD_AGY_HOOKS=$(had .agents/hooks.json)
HAD_ENV_EXAMPLE=$(had .env.example)
HAD_AGENTS=$(had AGENTS.md)
HAD_CLAUDE_MD=$(had CLAUDE.md)
HAD_HARNESS=$(had .harness/HARNESS.md)

mode="신규 설치"; (( UPDATE )) && mode="업데이트"; (( DRY )) && mode="$mode (dry-run: 아무것도 바꾸지 않음)"
echo "harness-kit → $T [$mode]"
kit_ver_of() { local v=""; [[ -f $1/.harness/VERSION ]] && v=$(head -1 "$1/.harness/VERSION" | tr -d '[:space:]'); echo "${v:-unknown}"; }
ver_label() { if [[ $1 == unknown ]]; then echo unknown; else echo "v$1"; fi; }
NEW_VER=$(kit_ver_of "$KIT"); OLD_VER=$(kit_ver_of "$T")
if (( UPDATE && ! HAD_HARNESS )); then
  echo "알림: 설치 흔적(.harness/HARNESS.md)이 없어 신규 설치처럼 진행한다(기존 파일을 덮어쓰지 않는다)"; UPDATE=0
fi
(( UPDATE )) && echo "버전: $(ver_label "$OLD_VER") → $(ver_label "$NEW_VER")"
# 업데이트: 예전 코어(≤ v4.4)나 팩으로 설치된 smoke.sh·stack-run.sh는 그 팩의 스크립트로 함께 갱신한다
if (( UPDATE )); then
  [[ -e $T/scripts/smoke.sh ]] && add_pack app
  [[ -e $T/scripts/stack-run.sh ]] && add_pack monorepo
fi

NOTES=""   # 마지막에 모아 보여 줄 안내 (줄바꿈 구분)
note() { NOTES="$NOTES$*$NL"; }

# ── 2. 코어 복사 ──────────────────────────────────────────────────
core_files() {
  ( cd "$KIT" && find . -name .DS_Store -prune -o -type f -print ) | sed 's|^\./||' | while IFS= read -r f; do
    case " $EXCL_TOP " in *" ${f%%/*} "*) continue ;; esac
    case $f in
      .env.example) ;;
      .env|.env.*|.harness/models.local.env|.harness/metrics/*|.harness/check.log|.harness/test.log|.harness/smoke/*|.harness/verify/*) continue ;;
      .harness/stacks.conf|.harness/reviews/.pending|.harness/reviews/.logs/*|.harness/reviews/*.md|.harness/.bak/*|.harness/.gate/*|reports/*|*.bak) continue ;;
    esac
    printf '%s\n' "$f"
  done | LC_ALL=C sort
}
kit_owned() {
  case $1 in
    scripts/smoke.d/*) return 1 ;;
    scripts/*|.githooks/*|.harness/HARNESS.md|.harness/TROUBLESHOOTING.md|.harness/VERSION) return 0 ;;
    .harness/templates/review.md|.harness/templates/task.md|.harness/templates/audit.md|.harness/templates/pr.md) return 0 ;;
  esac
  return 1
}

NEW_FILES=""; CHANGED=""; n_new=0
while IFS= read -r f; do
  if [[ -e $T/$f || -L $T/$f ]]; then
    kit_owned "$f" && ! cmp -s "$KIT/$f" "$T/$f" && CHANGED="$CHANGED$f$NL"
  else
    NEW_FILES="$NEW_FILES$f$NL"; n_new=$((n_new + 1))
  fi
done < <(core_files)

RSYNC_EX=(--exclude .DS_Store --exclude '*.bak' --include /.env.example)
set -f   # 패턴(.env.* 등)이 현재 폴더 기준으로 글롭 확장되지 않게
for x in $EXCL_TOP $RUNTIME_EX; do RSYNC_EX+=(--exclude "/$x"); done
set +f

if (( DRY )); then
  echo "[코어] 새로 복사할 파일 ${n_new}개 (이미 있는 파일은 건너뜀)"
  [[ -z $NEW_FILES ]] || printf '%s' "$NEW_FILES" | sed 's/^/  + /'
  if (( UPDATE )); then
    [[ -z $CHANGED ]] || { echo "[코어] 갱신할 키트 소유 파일 (기존 내용은 .harness/.bak/<시각>/에 백업):"; printf '%s' "$CHANGED" | sed 's/^/  ~ /'; }
    for f in $REMOVED_FILES; do [[ -e $T/$f ]] && echo "  - $f → .harness/.bak/<시각>/$f (제거된 키트 파일)"; done
  fi
else
  BACKED=""; BAK_DIR=""
  # backup <경로> <cp|mv>: 실행 1회당 폴더 하나(.harness/.bak/<시각>[-N]/)에 루트 기준 경로를 그대로 살려 보관한다
  backup() {
    local n=0 base
    if [[ -z $BAK_DIR ]]; then
      base=".harness/.bak/$(date +%Y%m%d-%H%M%S)"; BAK_DIR=$base
      while [[ -e $T/$BAK_DIR ]]; do n=$((n + 1)); BAK_DIR="$base-$n"; done
    fi
    mkdir -p "$T/$BAK_DIR/$(dirname "$1")" || return 1
    if [[ $2 == mv ]]; then mv "$T/$1" "$T/$BAK_DIR/$1"; else cp -p "$T/$1" "$T/$BAK_DIR/$1"; fi
  }
  if (( UPDATE )); then
    while IFS= read -r f; do
      [[ -n $f ]] || continue
      backup "$f" cp && cp -p "$KIT/$f" "$T/$f" || die "갱신 실패: $f"
      BACKED="$BACKED  ~ $f$NL"
    done <<<"$CHANGED"
    for f in $REMOVED_FILES; do
      [[ -e $T/$f ]] || continue
      backup "$f" mv || die "정리 실패: $f"
      BACKED="$BACKED  - $f 제거$NL"
    done
  fi
  rsync -a --ignore-existing "${RSYNC_EX[@]}" "$KIT/" "$T/" || die "코어 복사 실패 (rsync)"
  echo "[코어] 새 파일 ${n_new}개 복사, 기존 파일은 그대로 둠"
  if [[ -n ${BACKED:-} ]]; then
    echo "[업데이트] 키트 소유 파일 갱신:"; printf '%s' "$BACKED"
    echo "백업 위치: ${BAK_DIR}/"
    note "갱신 전 내용은 ${BAK_DIR}/에 있다(gitignore). 프로젝트에서 고친 부분이 있었다면 옮긴 뒤 그 폴더를 지운다."
  fi
fi
# 개인 설정(--main·--review·--orch): 코어 복사 뒤에 쓴다. 확인(doctor.sh --cli)은 마지막에 한 번만 돈다
if [[ ${#CFG_ARGS[@]} -gt 0 ]]; then
  echo "[개인 설정] .harness/models.local.env"
  if (( DRY )); then
    printf '%s\n' "$CFG_PREVIEW" | sed 's/^/  /'
  else
    "$KIT/scripts/configure.sh" --root "$T" --no-doctor "${CFG_ARGS[@]}" 2>&1 | sed 's/^/  /'
    [[ ${PIPESTATUS[0]} -eq 0 ]] || die "개인 설정 쓰기 실패 (scripts/configure.sh)"
  fi
fi
if (( ! UPDATE )) && [[ -n $CHANGED ]]; then
  if (( HAD_HARNESS )); then
    note "이미 설치된 프로젝트다. 키트 스크립트 $(printf '%s' "$CHANGED" | grep -c .)개가 키트와 다르다 — 갱신하려면 --update로 다시 실행한다."
  else
    note "프로젝트에 키트와 이름이 같은 파일이 있어 키트 버전을 복사하지 않았다: $(printf '%s' "$CHANGED" | tr '\n' ' ')— 하네스가 이 파일을 부르므로 이름을 바꾸거나 내용을 합친다."
  fi
fi
gate_hooked() { grep -qF "stop-gate.sh $1 start" "$T/$2" 2>/dev/null && grep -qF "stop-gate.sh $1 stop" "$T/$2" 2>/dev/null; }   # 검사 게이트 훅 start·stop 둘 다
if (( HAD_CLAUDE_SETTINGS )); then
  note "기존 .claude/settings.json을 보존했다 → 키트 $KIT/.claude/settings.json 의 permissions.deny 항목을 직접 합친다."
  gate_hooked claude .claude/settings.json \
    || note "검사 게이트 훅(Claude)이 연결되지 않았다 → 키트 .claude/settings.json 의 hooks(SessionStart·Stop)와 deny 2줄(Edit(.codex/hooks.json)·Edit(.agents/hooks.json))을 합친다."
fi
(( HAD_CODEX_HOOKS )) && ! gate_hooked codex .codex/hooks.json && note "기존 .codex/hooks.json을 보존했다 → 키트 $KIT/.codex/hooks.json 의 hooks(SessionStart·Stop)를 합친다."
(( HAD_AGY_HOOKS )) && ! gate_hooked agy .agents/hooks.json && note "기존 .agents/hooks.json을 보존했다 → 키트 $KIT/.agents/hooks.json 의 SessionStart·Stop을 합친다."
(( UPDATE && ! HAD_POST_COMMIT )) && note "v4.6.0부터 코드 커밋 직후 교차 리뷰가 자동으로 돈다(.githooks/post-commit, ID R-<커밋>). 끄려면 harness.conf에 AUTO_REVIEW=0, 한 번만 끄려면 HARNESS_NO_AUTO_REVIEW=1 git commit …"
if (( UPDATE )); then
  moved=""; for f in $MOVED_EXPERIMENTAL; do [[ -e $T/$f ]] && moved="$moved $f"; done
  [[ -z $moved ]] || note "v4.5.0부터 코어가 아닌 파일(키트 experimental/):${moved} — 업데이트하지 않는다. 쓰지 않으면 지우고, 쓰면 키트 experimental/README.md를 본다."
fi
if (( HAD_AGENTS )) && ! grep -q 'HARNESS\.md' "$T/AGENTS.md" 2>/dev/null; then
  note "기존 AGENTS.md를 보존했다 → 키트 양식($KIT/AGENTS.md)의 필요한 절과 'HARNESS.md를 읽는다' 안내를 합친다."
fi
if (( HAD_CLAUDE_MD )) && ! grep -q '\.harness/HARNESS\.md' "$T/CLAUDE.md" 2>/dev/null; then
  note "기존 CLAUDE.md를 보존했다 → 두 줄을 추가해야 하네스 규칙이 로드된다: @AGENTS.md / @.harness/HARNESS.md"
fi

# ── 3. 팩 ────────────────────────────────────────────────────────
pack_owned() { case $1 in scripts/smoke.d/*) return 1 ;; scripts/*) return 0 ;; esac; return 1; }   # 업데이트 때 갱신하는 팩 파일
COPIED_PACKS=""
copy_pack() { # copy_pack <이름> [이유]: 새 파일만 복사. --update면 팩 소유 스크립트를 백업 후 갱신
  local p=$1 why=${2:-} n=0 f upd=""
  case " $COPIED_PACKS " in *" $p "*) return 0 ;; esac
  COPIED_PACKS="${COPIED_PACKS:+$COPIED_PACKS }$p"
  if (( UPDATE )); then
    while IFS= read -r f; do
      pack_owned "$f" && [[ -e $T/$f ]] && ! cmp -s "$KIT/packs/$p/$f" "$T/$f" && upd="$upd$f$NL"
    done < <( cd "$KIT/packs/$p" && find . -name .DS_Store -prune -o -type f -print | sed 's|^\./||' | LC_ALL=C sort )
  fi
  if (( DRY )); then
    while IFS= read -r f; do [[ -e $T/$f ]] || { echo "  + $f"; n=$((n + 1)); }; done \
      < <( cd "$KIT/packs/$p" && find . -name .DS_Store -prune -o -type f -print | sed 's|^\./||' | LC_ALL=C sort )
    [[ -z $upd ]] || printf '%s' "$upd" | sed 's/^/  ~ /'
    echo "[팩 $p] 새로 복사할 파일 ${n}개${why:+ ($why)}"
  else
    while IFS= read -r f; do
      [[ -n $f ]] || continue
      backup "$f" cp && cp -p "$KIT/packs/$p/$f" "$T/$f" || die "팩 갱신 실패: $f"
      echo "  ~ $f"
    done <<<"$upd"
    rsync -a --ignore-existing --exclude .DS_Store "$KIT/packs/$p/" "$T/" || die "팩 복사 실패: $p"
    echo "[팩 $p] 복사 완료 (기존 파일은 그대로 둠)${why:+ — $why}"
  fi
  case $p in
    app)      note "팩 app: START_CMD·HEALTH_PATH(harness.conf)를 확인하고 scripts/verify.sh(→ smoke.sh)로 기동 스모크를 돌린다. 시나리오는 scripts/smoke.d/에 추가한다." ;;
    monorepo) note "팩 monorepo: .harness/stacks.conf(<디렉터리>|<lint|arch|test>|<명령>)를 확인한다. README \"멀티 스택\"." ;;
    ui)       note "팩 ui: AGENTS.md 0절에 docs/design-system.md 경로를 추가하고, Playwright 설치를 확인한다(npx playwright install)." ;;
    infra)    note "팩 infra: docs/design-infra.md를 확인한다(1차 경계 = read-only 자격증명). .claude/settings.infra.example.json을 검토한다." ;;
    cli)      note "팩 cli: harness.conf.cli.example을 참고해 harness.conf의 VERIFY_CMD를 설정한다." ;;
  esac
}
for p in $PACKS; do copy_pack "$p"; done

# ── 5. 스택 감지 (계획만 세우고, 4·5단계에서 적용) ─────────────────
# detect_dir <디렉터리>: D_STACK·D_TEST·D_REPORTS·D_LINT·D_BUILD·D_START·D_NOTE를 채운다. 감지 못 하면 1
has_any() { local d=$1 f; shift; for f in "$@"; do [[ -e $d/$f ]] && return 0; done; return 1; }
grep_any() { local re=$1 d=$2 f; shift 2; for f in "$@"; do [[ -f $d/$f ]] && grep -qiE "$re" "$d/$f" && return 0; done; return 1; }
has_tf() { local f; for f in "$1"/*.tf; do [[ -e $f ]] && return 0; done; return 1; }
node_scripts() { # node_scripts <package.json>: "이름<TAB>명령" 줄
  if command -v node >/dev/null; then
    node -e 'try{const s=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")).scripts||{};
      for(const k of Object.keys(s))console.log(k+"\t"+String(s[k]).replace(/[\t\r\n]/g," "))}catch(e){process.exit(1)}' "$1" && return 0
  fi
  # node가 없으면 단순 파서(scripts 객체 안에 중괄호가 없다고 가정)
  tr -d '\n\r' <"$1" | grep -oE '"scripts"[[:space:]]*:[[:space:]]*\{[^}]*\}' | head -1 \
    | grep -oE '"[^"]+"[[:space:]]*:[[:space:]]*"([^"\\]|\\.)*"' \
    | awk '{ match($0, /^"[^"]+"/); k = substr($0, 2, RLENGTH - 2); r = substr($0, RLENGTH + 1)
             sub(/^[[:space:]]*:[[:space:]]*"/, "", r); sub(/"$/, "", r); print k "\t" r }'
}
detect_dir() {
  local d=$1 g m pm pre scripts
  D_STACK=""; D_TEST=""; D_REPORTS=""; D_LINT=""; D_BUILD=""; D_START=""; D_NOTE=""
  if has_any "$d" build.gradle build.gradle.kts; then
    g=gradle; [[ -f $d/gradlew ]] && g=./gradlew
    D_STACK=Gradle; D_TEST="$g test --console=plain"; D_REPORTS="build/test-results/*/TEST-*.xml"
    if grep_any 'org\.springframework\.boot' "$d" build.gradle build.gradle.kts; then
      D_STACK="Gradle (Spring Boot)"; D_BUILD="$g -q bootJar"
      D_START='java -jar "$(ls build/libs/*.jar | grep -v -- -plain.jar | head -1)" --server.port=$PORT'
    fi
  elif has_any "$d" pom.xml; then
    m=mvn; [[ -f $d/mvnw ]] && m=./mvnw
    D_STACK=Maven; D_TEST="$m test"; D_REPORTS="target/surefire-reports/TEST-*.xml"
    if grep_any 'spring-boot' "$d" pom.xml; then
      D_STACK="Maven (Spring Boot)"; D_BUILD="$m -q -DskipTests package"
      D_START='java -jar "$(ls target/*.jar | head -1)" --server.port=$PORT'
    fi
  elif has_any "$d" package.json; then
    pm=npm
    if has_any "$d" pnpm-lock.yaml; then pm=pnpm; elif has_any "$d" yarn.lock; then pm=yarn; elif has_any "$d" bun.lockb bun.lock; then pm=bun; fi
    D_STACK="Node ($pm)"; scripts=$(node_scripts "$d/package.json" 2>/dev/null || true)
    if printf '%s\n' "$scripts" | grep -q "^test$TAB"; then
      if printf '%s\n' "$scripts" | grep "^test$TAB" | grep -q 'no test specified'; then
        D_NOTE="package.json의 test 스크립트가 npm init 기본값이라 TEST_CMD를 비워 둠"
      elif [[ $pm == npm ]]; then D_TEST="npm test"; else D_TEST="$pm run test"; fi
    fi
    printf '%s\n' "$scripts" | grep -q "^lint$TAB"  && D_LINT="$pm run lint"
    printf '%s\n' "$scripts" | grep -q "^build$TAB" && D_BUILD="$pm run build"
    printf '%s\n' "$scripts" | grep -q "^start$TAB" && D_START="PORT=\$PORT $pm run start"
  elif has_any "$d" pyproject.toml requirements.txt requirements-dev.txt setup.cfg setup.py Pipfile; then
    pre=""; has_any "$d" uv.lock && pre="uv run "; has_any "$d" poetry.lock && pre="poetry run "
    D_STACK=Python
    if grep_any 'pytest' "$d" pyproject.toml requirements.txt requirements-dev.txt requirements-test.txt setup.cfg Pipfile \
       || has_any "$d" pytest.ini tests; then
      D_TEST="${pre}pytest --junitxml=reports/junit.xml"; D_REPORTS="reports/junit.xml"
      D_NOTE="테스트가 0개면 pytest가 exit 5로 끝나 check.sh가 실패한다"
    else
      D_NOTE="pytest를 찾지 못해 TEST_CMD를 비워 둠"
    fi
    if grep_any 'ruff' "$d" pyproject.toml requirements.txt requirements-dev.txt setup.cfg Pipfile || has_any "$d" ruff.toml .ruff.toml; then
      D_LINT="${pre}ruff check ."
    fi
  elif has_any "$d" go.mod; then
    D_STACK=Go; D_TEST="go test ./..."
    has_any "$d" .golangci.yml .golangci.yaml .golangci.toml .golangci.json && D_LINT="golangci-lint run"
  elif has_any "$d" Cargo.toml; then
    D_STACK=Rust; D_TEST="cargo test"
    command -v cargo-clippy >/dev/null && D_LINT="cargo clippy --all-targets"   # -D warnings는 넣지 않는다(저장소 CI보다 엄격하면 첫 검사부터 FAIL)
    D_NOTE="cargo test는 JUnit 리포트를 만들지 않아 test.sh가 로그에서 실패 줄을 찾는다"
  elif has_tf "$d"; then
    D_STACK=Terraform; D_TEST="terraform validate"; D_LINT="tflint"
    D_NOTE="terraform validate는 terraform init 이후에 동작한다"
  else
    return 1
  fi
  return 0
}

# 모노레포: 하위 1단계 폴더 2곳 이상에 스택 파일이 있으면 자동 설정 대신 안내
SUBSTACKS=""
for d in "$T"/*/; do
  d=${d%/}; b=${d##*/}
  [[ -d $d ]] || continue
  case $b in .*|node_modules|vendor|build|dist|target|out|venv|scripts|docs|packs) continue ;; esac
  (( KIT_INSIDE )) && [[ $d == "$KIT" ]] && continue
  detect_dir "$d" && SUBSTACKS="$SUBSTACKS$b$NL"
done
n_sub=$(printf '%s' "$SUBSTACKS" | grep -c . || true)

CONF_PLAN=""; NEED_REPORTS=0
if (( HAD_CONF )); then
  echo "[스택] 기존 harness.conf를 유지한다 (감지 생략)"
elif (( n_sub >= 2 )); then
  echo "[스택] 모노레포로 보인다(스택 폴더 ${n_sub}곳) — harness.conf를 자동으로 채우지 않는다"
  STACKS_TXT="# <디렉터리>|<lint|arch|test>|<명령>  (명령은 저장소 루트에서 실행한다. install.sh 자동 감지)$NL"
  ST_LINT=0; ST_REPORTS=""
  while IFS= read -r b; do
    [[ -n $b ]] || continue
    detect_dir "$T/$b"
    if [[ -n $D_LINT ]]; then STACKS_TXT="$STACKS_TXT$b|lint|cd $b && $D_LINT$NL"; ST_LINT=1; fi
    if [[ -n $D_TEST ]]; then
      STACKS_TXT="$STACKS_TXT$b|test|cd $b && ${D_TEST//reports\/junit.xml/../reports/junit-$b.xml}$NL"
      case $D_REPORTS in
        "") ;;
        reports/junit.xml) ST_REPORTS="${ST_REPORTS:+$ST_REPORTS }reports/junit-$b.xml" ;;
        *) ST_REPORTS="${ST_REPORTS:+$ST_REPORTS }$b/$D_REPORTS" ;;
      esac
    else STACKS_TXT="$STACKS_TXT# $b ($D_STACK): test 명령을 직접 적는다$NL"; fi
  done <<<"$SUBSTACKS"
  echo "  .harness/stacks.conf (<디렉터리>|<lint|arch|test>|<명령>):"
  printf '%s' "$STACKS_TXT" | sed '1d; s/^/    /'
  ST_CONF="TEST_CMD${TAB}scripts/stack-run.sh test$NL"
  (( ST_LINT )) && ST_CONF="${ST_CONF}LINT_CMD${TAB}scripts/stack-run.sh lint$NL"
  [[ -z $ST_REPORTS ]] || ST_CONF="${ST_CONF}TEST_REPORTS${TAB}$ST_REPORTS$NL"
  echo "  harness.conf: $(printf '%s' "$ST_CONF" | tr '\t' '=' | tr '\n' ' ')"
  do_write=0
  if [[ -e $T/.harness/stacks.conf ]]; then
    echo "  .harness/stacks.conf가 이미 있다 — 만들지 않는다"
  elif (( DRY )); then
    (( WRITE_STACKS )) && echo "  (--write-stacks: 위 내용으로 만들 예정)"
  elif (( WRITE_STACKS )); then do_write=1
  elif (( INTERACTIVE )); then
    printf '  이 내용으로 .harness/stacks.conf를 만들고 harness.conf에 연결할까요? [y/N] '; read -r ans || ans=""
    case $ans in y|Y|yes|YES) do_write=1 ;; esac
  fi
  if (( do_write )); then
    mkdir -p "$T/.harness" && printf '%s' "$STACKS_TXT" >"$T/.harness/stacks.conf" || die ".harness/stacks.conf 쓰기 실패"
    CONF_PLAN="$ST_CONF"; echo "  → .harness/stacks.conf 생성, harness.conf 연결"
    copy_pack monorepo "stacks.conf 연결"
    note "모노레포: 자동 감지한 .harness/stacks.conf를 확인한다(빠진 스택·lint 명령 추가). README \"멀티 스택\"."
  else
    note "모노레포: 위 예시로 .harness/stacks.conf를 만들고 harness.conf를 연결한다(--write-stacks로 자동 생성, 또는 --pack monorepo 뒤 직접 작성. README \"멀티 스택\")."
  fi
  NEED_REPORTS=1
elif detect_dir "$T"; then
  echo "[스택] 감지: $D_STACK"
  for k in TEST_CMD TEST_REPORTS LINT_CMD BUILD_CMD START_CMD; do
    case $k in TEST_CMD) v=$D_TEST ;; TEST_REPORTS) v=$D_REPORTS ;; LINT_CMD) v=$D_LINT ;; BUILD_CMD) v=$D_BUILD ;; START_CMD) v=$D_START ;; esac
    [[ -n $v ]] || continue
    CONF_PLAN="$CONF_PLAN$k$TAB$v$NL"; echo "  $k=$v"
  done
  [[ -z $D_NOTE ]] || echo "  참고: $D_NOTE"
  [[ $D_TEST == *reports/* ]] && NEED_REPORTS=1
  [[ -n $D_START ]] && copy_pack app "START_CMD 감지"
  echo "  감지 결과가 틀리면 harness.conf를 고친 뒤 scripts/check.sh를 실행한다"
else
  echo "[스택] 감지한 스택 없음 — harness.conf는 빈 템플릿 그대로 (check.sh: PASS / 미설정: LINT·ARCH·TEST)"
fi

# set_conf <키> <값>: harness.conf의 첫 "<키>=" 줄을 바꾼다(없으면 끝에 추가). 파일 권한을 유지한다
set_conf() {
  local f="$T/harness.conf" tmp
  case $2 in *\'*) die "작은따옴표가 든 값은 자동으로 쓰지 않는다: $1" ;; esac
  tmp=$(mktemp "${TMPDIR:-/tmp}/harness-conf.XXXXXX") || die "임시 파일 생성 실패"
  K=$1 V=$2 awk 'BEGIN { k = ENVIRON["K"]; v = ENVIRON["V"]; q = sprintf("%c", 39); line = k "=" q v q "   # install.sh 자동 감지" }
    !done && index($0, k "=") == 1 { print line; done = 1; next } { print }
    END { if (!done) print line }' "$f" >"$tmp" && cat "$tmp" >"$f"
  local rc=$?; rm -f "$tmp"; (( rc == 0 )) || die "harness.conf 수정 실패: $1"
}
if (( ! DRY )) && [[ -n $CONF_PLAN ]]; then
  while IFS=$TAB read -r k v; do [[ -n $k ]] && set_conf "$k" "$v"; done <<<"$CONF_PLAN"
fi

# ── 4. .gitignore 병합 ────────────────────────────────────────────
GI="$T/.gitignore"
lines=$IGNORE_LINES; (( NEED_REPORTS )) && lines="$lines${NL}reports/"
missing=$(while IFS= read -r l; do
  [[ -f $GI ]] && grep -qxF -- "$l" "$GI" && continue
  printf '%s\n' "$l"
done <<<"$lines")
if [[ -z $missing ]]; then
  echo "[.gitignore] 필요한 줄이 모두 있음"
elif (( DRY )); then
  echo "[.gitignore] 추가할 줄: $(printf '%s' "$missing" | tr '\n' ' ')"
else
  [[ -s $GI && -n $(tail -c1 "$GI") ]] && echo >>"$GI"   # 마지막 줄 개행 보정
  printf '%s\n' "$missing" >>"$GI" || die ".gitignore 쓰기 실패"
  echo "[.gitignore] $(printf '%s\n' "$missing" | grep -c .)줄 추가"
fi

if (( ! DRY )) && git -C "$T" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  for f in .claude/settings.json .codex/hooks.json .agents/hooks.json; do
    [[ -f $T/$f ]] && git -C "$T" check-ignore -q --no-index "$f" \
      && note ".gitignore가 $f 을 제외한다 — 시크릿 deny 규칙·검사 게이트 훅이 커밋되지 않아 팀·리뷰어와 공유되지 않는다 → .gitignore에 !$f 을 추가한다."
  done
fi

# ── 6. Git 훅 연결 (기존 훅 보호) ──────────────────────────────────
IS_GIT=0
if top=$(git -C "$T" rev-parse --show-toplevel 2>/dev/null) && [[ -n $top ]]; then
  top=$(cd "$top" && pwd -P)
  if [[ $top != "$T" ]]; then
    echo "[훅] 대상이 Git 저장소의 루트가 아니다($top) — core.hooksPath를 바꾸지 않는다"
    note "Git 루트가 아닌 하위 폴더에 설치했다. 훅은 저장소 루트 기준으로 돈다 — 루트에 설치하거나 기존 훅에서 $T/.githooks/pre-commit을 호출한다."
  else
    IS_GIT=1
  fi
else
  echo "[훅] Git 저장소가 아니다 — 훅 연결을 건너뛴다"
  note "git init 후 훅을 연결한다: git config core.hooksPath .githooks"
fi
if (( IS_GIT )); then
  cur=$(git -C "$T" config --get core.hooksPath 2>/dev/null || true)
  existing=""
  if [[ -z $cur ]]; then
    hd=$(git -C "$T" rev-parse --git-path hooks 2>/dev/null || true)
    [[ -n $hd && $hd != /* ]] && hd="$T/$hd"
    if [[ -n $hd && -d $hd ]]; then
      for h in "$hd"/*; do
        [[ -f $h && -x $h ]] || continue
        case $h in *.sample) continue ;; esac
        existing="$existing ${h##*/}"
      done
    fi
  fi
  if [[ $cur == .githooks ]]; then
    echo "[훅] 이미 연결됨 (core.hooksPath=.githooks)"
  elif [[ -n $cur ]]; then
    echo "[훅] 기존 core.hooksPath=$cur 를 유지한다 (바꾸지 않음)"
    note "기존 훅 폴더($cur)의 pre-commit 끝에 한 줄을 추가해 키트 검사를 함께 돌린다:  .githooks/pre-commit || exit 1 (자동 리뷰는 post-commit에:  .githooks/post-commit || true)"
  elif [[ -n $existing ]]; then
    echo "[훅] .git/hooks에 기존 훅이 있다(${existing# }) — core.hooksPath를 바꾸지 않는다"
    note "기존 훅(pre-commit 프레임워크·lefthook·수동 훅)에서 키트 검사를 호출하도록 통합한다. 예) 기존 pre-commit 끝에:  .githooks/pre-commit || exit 1 · post-commit에:  .githooks/post-commit || true (자동 리뷰)"
  elif (( DRY )); then
    echo "[훅] 설정 예정: git config core.hooksPath .githooks"
  else
    git -C "$T" config core.hooksPath .githooks || die "core.hooksPath 설정 실패"
    echo "[훅] 연결: core.hooksPath=.githooks"
  fi
fi

# ── 7. 시크릿 양식 · 마무리 ───────────────────────────────────────
# 비밀 키 목록과 시크릿 파일 위치는 키트의 lib.sh 규칙으로 읽기만 한다(대상에 아무것도 쓰지 않는다)
secret_info() {
  bash -c 'source "$1/scripts/lib.sh" >/dev/null 2>&1 || exit 1
           ROOT=$2; HARNESS="$2/.harness"; ENV_SCHEMA="$2/.env.example"
           printf "%s\t%s\n" "$(secret_target)" "$(secret_keys | tr "\n" " ")"' _ "$KIT" "$T"
}
secret_warn() { bash -c 'source "$1/scripts/lib.sh" >/dev/null 2>&1 || exit 0; ROOT=$2; secret_deny_warnings' _ "$KIT" "$T"; }
if [[ -f $T/.env.example ]]; then
  IFS=$TAB read -r starget skeys < <(secret_info) || true   # 경로를 앞에 둔다(탭은 IFS 공백이라 빈 첫 칸이 사라진다)
  skeys=${skeys:-}; skeys=${skeys% }; starget=${starget:-}
  if [[ -z $skeys ]]; then
    (( HAD_ENV_EXAMPLE )) && grep -qiE '^[[:space:]]*(export[[:space:]]+)?[A-Za-z0-9_]*(KEY|SECRET|TOKEN|PASS|PWD|CREDENTIAL|AUTH|PRIVATE)[A-Za-z0-9_]*[[:space:]]*=' "$T/.env.example" \
      && note "기존 .env.example에 비밀로 보이는 키가 있지만 값이 채워져 있어 비밀로 인식하지 못했다 → 비밀 키는 값을 비운 줄(KEY=)로 적어야 env-check·init-secrets가 인식한다."
  elif [[ -f $starget ]]; then
    echo "[시크릿] 시크릿 파일 있음: $starget (빠진 키는 scripts/init-secrets.sh가 덧붙인다)"
  elif (( INTERACTIVE )); then
    echo "[시크릿] 비밀 키($skeys)의 값을 담을 파일을 저장소 밖에 만든다: $starget (폴더 700, 파일 600)"
    printf '  지금 만들까요? [y/N] '; read -r ans || ans=""
    case $ans in
      y|Y|yes|YES) ( cd "$T" && scripts/init-secrets.sh ) || echo "  init-secrets.sh 실패 — 직접 실행한다" ;;
      *) note "시크릿 파일 양식 만들기: scripts/init-secrets.sh  (→ $starget)" ;;
    esac
  else
    echo "[시크릿] 비밀 키($skeys)가 있다 — 저장소 밖에 파일을 만들지 않고 명령만 안내한다"
    note "시크릿 파일 양식 만들기: scripts/init-secrets.sh  (→ $starget)"
  fi
fi
while IFS= read -r m; do [[ -n $m ]] && note "$m"; done < <(secret_warn)   # deny 범위 밖 사용자 지정 위치
(( KIT_INSIDE )) && note "키트가 프로젝트 안($KIT)에 있다. 설치 완료 뒤 이 폴더를 지우거나 .gitignore에 추가한다(프로젝트에 커밋되지 않게)."

# 마무리 순서: ① 교차 리뷰 CLI 확인(출력 캡처) ② 필요할 때만 개인 설정 명령 안내 ③ 확인할 것·다음 할 일
if (( ! DRY )) && [[ -x $T/scripts/doctor.sh ]]; then
  echo; DOC_OUT=$(cd "$T" && scripts/doctor.sh --cli 2>/dev/null) || true   # 없으면 models.local.env 예시를 보여 준다
  printf '%s\n' "$DOC_OUT"
  ask_cfg=0
  if (( INTERACTIVE && ! UPDATE )) && [[ ! -f $T/.harness/models.local.env && -x $T/scripts/configure.sh ]]; then
    [[ $DOC_OUT == *"[WARN]"* ]] && ask_cfg=1          # 기본 리뷰어 CLI가 없는 등
  fi
  (( ask_cfg )) && note "메인·리뷰어 개인 설정: scripts/configure.sh --main <벤더> --review <슬롯> (현재 값: scripts/configure.sh --show)"
fi
if [[ -n $NOTES ]]; then echo; echo "확인할 것:"; printf '%s' "$NOTES" | sed 's/^/  · /'; fi
echo
if (( DRY )); then
  echo "dry-run이라 아무것도 바꾸지 않았다. 옵션에서 --dry-run을 빼고 다시 실행하면 적용된다."
else
  (( UPDATE )) && echo "업데이트 완료: $(ver_label "$OLD_VER") → $(ver_label "$NEW_VER")"
  echo "다음 할 일:"
  echo "  1. AGENTS.md의 <...> 자리를 채운다 (명세·구조 규칙·보안 규칙) — 에이전트에게 맡기는 프롬프트는 README \"설치 후 초기 세팅\""
  echo "  2. harness.conf를 확인하고 scripts/check.sh를 실행한다 (전체 상태: scripts/doctor.sh)"
  echo "  3. 비밀 값이 필요하면 .env.example에 KEY= 를 추가 → scripts/init-secrets.sh → 값 입력 → scripts/env-check.sh"
  echo "  4. 메인·리뷰어 벤더를 바꾸려면 scripts/configure.sh (문제가 생기면 .harness/TROUBLESHOOTING.md)"
fi
