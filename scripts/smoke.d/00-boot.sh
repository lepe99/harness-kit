# 예시 시나리오: 앱 기동 확인. 시나리오 파일은 smoke.sh 안에서 source되므로 api·check·${OUT}·${BASE}를 쓸 수 있다.
# check <이름> <METHOD> <경로> <JSON|""> <jq 판정식|""> [기대 상태코드=200]
check 00-home GET "$HEALTH_PATH" "" ""
# check 00-api-list GET /api/items "" '(. | length) >= 0'
# check 00-bad-request POST /api/items '{"name":""}' '.status == 400' 400
