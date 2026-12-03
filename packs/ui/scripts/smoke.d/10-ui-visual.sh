# UI 시각 증거 시나리오 (packs/ui). smoke.sh 안에서 source된다 — ${BASE}·${SMOKE_OUT}·${OUT}·check·FAILS를 쓸 수 있다.
# 수집: 페이지마다 데스크톱(1440x900)·모바일(390x844) 스크린샷 desktop-<이름>.png·mobile-<이름>.png,
#       브라우저 콘솔 오류·페이지 예외·네트워크 5xx 목록 ui-errors.txt (1건이라도 있으면 실패), UI_VIDEO=1이면 녹화 *.webm
# 설정(harness.conf, 선택):
#   UI_PATHS="/ /login"        찍을 경로(공백 구분, 기본 "/")
#   UI_NODE_DIR="web"          playwright가 설치된 node_modules의 위치(모노레포의 프론트 폴더, 기본 저장소 루트)
#   UI_DRIVER_CMD="..."        Playwright 대신 프로젝트 검증 CLI(verify-<app> 등)를 쓸 때. BASE·SMOKE_OUT 환경변수로 받는다
#   UI_VIDEO=1                 페이지 녹화(webm)도 남긴다
# 드라이버가 없으면 통과시키지 않고 설치 안내와 함께 실패한다(fail-closed).
# 한계: smoke.sh는 START_CMD 하나만 띄운다. 프론트 dev 서버·백엔드가 따로 떠야 하면 둘을 함께 띄우는 스크립트를 START_CMD로 쓰거나,
#       VERIFY_CMD(scripts/verify.sh)에서 통합 기동 스크립트를 연결한다.

if [[ -n ${UI_DRIVER_CMD:-} ]]; then
  BASE="$BASE" SMOKE_OUT="$SMOKE_OUT" bash -c "$UI_DRIVER_CMD" || { echo "FAIL ui-visual: UI_DRIVER_CMD 실패"; FAILS=$((FAILS + 1)); }
  return 0   # smoke.sh가 source하므로 return. 실패는 FAILS로 전달
fi

command -v node >/dev/null || { echo "FAIL ui-visual: node 없음 — Node.js와 playwright를 설치하거나 UI_DRIVER_CMD를 지정한다"; exit 1; }
_ui_dir="$ROOT/${UI_NODE_DIR:-.}"
if ! (cd "$_ui_dir" && node -e "require.resolve('playwright')" >/dev/null 2>&1); then
  echo "FAIL ui-visual: playwright를 찾을 수 없음 ($_ui_dir)"
  echo "  설치: (cd ${UI_NODE_DIR:-.} && npm i -D playwright && npx playwright install chromium) — 또는 UI_DRIVER_CMD로 다른 드라이버 지정"
  exit 1
fi

# 페이지 목록·출력 폴더는 환경변수로 넘긴다(BASE는 smoke.sh에서 export되지 않으므로 명시 전달)
(cd "$_ui_dir" && BASE="$BASE" SMOKE_OUT="$SMOKE_OUT" UI_PATHS="${UI_PATHS:-/}" UI_VIDEO="${UI_VIDEO:-0}" node -e '
const { chromium } = require("playwright");
const fs = require("fs"), path = require("path");
const base = process.env.BASE, out = process.env.SMOKE_OUT;
const paths = process.env.UI_PATHS.split(/\s+/).filter(Boolean);
const views = [["desktop", { width: 1440, height: 900 }], ["mobile", { width: 390, height: 844 }]];
const slug = (p) => (p.replace(/^\/+|\/+$/g, "").replace(/[^A-Za-z0-9._-]+/g, "_") || "home");
(async () => {
  const errors = [];
  const browser = await chromium.launch();
  try {
    for (const [name, viewport] of views) {
      const ctx = await browser.newContext({ viewport, ...(process.env.UI_VIDEO === "1" ? { recordVideo: { dir: out, size: viewport } } : {}) });
      const page = await ctx.newPage();
      page.on("console", (m) => { if (m.type() === "error") errors.push(`[${name}] console: ${m.text()}`); });
      page.on("pageerror", (e) => errors.push(`[${name}] pageerror: ${e.message}`));
      page.on("response", (r) => { if (r.status() >= 500) errors.push(`[${name}] ${r.status()} ${r.url()}`); });
      for (const p of paths) {
        const res = await page.goto(base + p, { waitUntil: "networkidle" });
        if (!res || res.status() >= 400) errors.push(`[${name}] ${p} -> ${res ? res.status() : "응답 없음"}`);
        await page.screenshot({ path: path.join(out, `${name}-${slug(p)}.png`), fullPage: true });
        console.log(`PASS screenshot ${name}-${slug(p)}.png`);
      }
      await ctx.close();
    }
  } finally { await browser.close(); }
  fs.writeFileSync(path.join(out, "ui-errors.txt"), errors.join("\n") + (errors.length ? "\n" : ""));
  if (errors.length) { console.log(`FAIL ui-visual: 콘솔 오류·예외·5xx ${errors.length}건 (ui-errors.txt)`); errors.slice(0, 10).forEach((e) => console.log("  " + e)); process.exit(1); }
  console.log("PASS ui-visual: 콘솔 오류·5xx 0건");
})().catch((e) => { console.log("FAIL ui-visual: " + e.message); process.exit(1); });
') || FAILS=$((FAILS + 1))
