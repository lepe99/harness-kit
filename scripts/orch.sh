# 오케스트레이터 디스패처. dispatch.sh·review-status.sh가 lib.sh 다음에 source한다. (bash 3.2 호환)
# ORCH_BACKEND(.harness/models.env → models.local.env → 환경변수, 기본 cli)에 맞는 scripts/orch.d/<이름>.sh 를 읽는다.
#   cli    외부 오케스트레이터 없이 claude -p·codex exec·agy(Antigravity) 를 백그라운드로 띄운다(기본. 읽기 전용, 최종 응답을 어댑터가 저장)
#   (experimental) paseo 어댑터는 키트 experimental/scripts/orch.d/paseo.sh — 복사해서 쓴다(experimental/README.md)
# 새 도구는 orch.d/<이름>.sh 에 아래 함수 6개를 같은 계약으로 구현한다. 나머지 스크립트는 고치지 않는다.
#   orch_available                 도구가 설치돼 있으면 0
#   orch_mode <provider>           권한 모드 ID 출력. 모르면 1 (호출자가 MODE_<provider> 설정을 안내)
#   orch_run <title> <provider/model> <mode> <thinking|""> <cwd> <label> <prompt> <out_file>
#                                  백그라운드로 띄우고 기다리지 않는다. agent ID 한 줄 출력, 실패하면 0이 아닌 값.
#                                  out_file: 결과 파일 경로(에이전트가 직접 쓰지 못하는 어댑터는 최종 응답을 여기에 저장)
#   orch_state <agent ID>          running | perm(권한 승인 대기) | ended(끝남·오류) | gone(찾을 수 없음) | unknown
#   orch_stop <agent ID>           중지 (실패해도 0)
#   orch_archive <agent ID>        끝난 에이전트를 목록에서 치운다 (실패해도 0, 지원하지 않으면 아무것도 안 함)
#   orch_usage <agent ID> <리뷰 ID> (선택) 끝난 리뷰어의 사용량을 .harness/metrics/reviewer-usage.jsonl에 한 줄 남긴다(실패해도 0).
#                                  review-status.sh --done이 부른다. cli는 실행기가 이미 남기므로 정의하지 않는다.
load_models   # review-status.sh처럼 load_models를 부르지 않는 호출자도 models.env의 ORCH_BACKEND를 읽게 한다
_orch_re='^[a-z0-9][a-z0-9_-]*$'   # 경로 조작(../)·내부 파일(_로 시작) 차단
[[ $ORCH_BACKEND =~ $_orch_re ]] || die "ORCH_BACKEND 값이 올바르지 않음: '$ORCH_BACKEND' (영문 소문자·숫자·_- 만, 예: cli)"
[[ -f "$ROOT/scripts/orch.d/$ORCH_BACKEND.sh" ]] || die "오케스트레이터 어댑터 없음: scripts/orch.d/$ORCH_BACKEND.sh (ORCH_BACKEND 확인. paseo는 키트 experimental/README.md)"
source "$ROOT/scripts/orch.d/$ORCH_BACKEND.sh"
