# 디자인 시스템 (packs/ui)

> 프로젝트마다 `<...>`를 채운다. UI 작업·시각 검수(`.harness/templates/ui-review.md`) 때만 읽는다(상시 로드하지 않는다).
> 기계적으로 막을 수 있는 규칙은 이 문서에 문장으로 두지 말고 3절처럼 `harness.conf`의 `LINT_CMD`·`ARCH_CHECK_CMD`로 강제한다.

## 1. 디자인 토큰
모든 색·간격·글자 크기는 토큰으로만 쓴다. 토큰 정의 위치: `<src/styles/tokens.css 또는 tailwind.config.ts의 theme>`

| 분류 | 토큰 | 값 | 용도 |
|---|---|---|---|
| 색 — 배경 | `<--color-bg>` / `<--color-bg-subtle>` | `<#...>` | 페이지 / 구획 |
| 색 — 텍스트 | `<--color-fg>` / `<--color-fg-muted>` | `<#...>` | 본문 / 보조 |
| 색 — 강조 | `<--color-accent>` | `<#...>` | 주요 버튼·링크 1종만 |
| 색 — 상태 | `<--color-danger>` · `<--color-success>` · `<--color-warning>` | `<#...>` | 오류·성공·경고 |
| 타이포 | `<text-xs ~ text-2xl>` | `<12 / 14 / 16 / 20 / 24 px>` | 크기 단계는 이 표 밖으로 늘리지 않는다 |
| 간격 | `<space-1 ~ space-8>` | `<4px 배수>` | margin·padding·gap |
| 모서리 | `<radius-sm / radius-md>` | `<4 / 8 px>` | |
| 그림자 | `<shadow-sm>` | | 떠 있는 요소(메뉴·모달)에만 |

- **명도 대비**: 본문 텍스트 4.5:1, 큰 텍스트·아이콘 3:1 이상(WCAG AA). 다크·라이트 모드 모두 확인한다.
- **다크 모드**: `<지원 / 미지원>`. 지원하면 토큰을 모드별로 바꾸고 컴포넌트 안에서 색을 분기하지 않는다.

## 2. 공용 UI 프리미티브
새 화면은 아래 컴포넌트를 조합한다. 같은 역할의 컴포넌트를 새로 만들지 않는다(필요하면 이 목록에 추가하는 커밋을 따로 한다).

| 컴포넌트 | 위치 | 비고 |
|---|---|---|
| `<Button>` | `<src/ui/Button.tsx>` | variant: primary·secondary·ghost |
| `<Input>` · `<Select>` · `<Checkbox>` | `<src/ui/>` | 레이블·오류 메시지 포함 |
| `<Dialog>` · `<Toast>` | `<src/ui/>` | 포커스 이동·Esc 닫기 |
| `<Stack>` · `<Grid>` | `<src/ui/layout/>` | 간격은 토큰 prop으로만 |

레퍼런스 톤앤매너: `<참고 서비스·스크린샷 경로 — 예) 정보 밀도 높은 대시보드, 장식 최소>`

## 3. 안티-슬롭 금지 목록 (AI가 자주 만드는 장식·우회)
| 금지 | 대신 | 강제 방법 |
|---|---|---|
| 토큰 밖 임의 색 `#3b82f6`, Tailwind 임의값 `bg-[#...]`·`p-[13px]` | 1절 토큰 | ESLint `no-restricted-syntax`(아래) |
| 인라인 `style={{...}}` | 클래스·토큰 | ESLint `react/forbid-dom-props`·`react/forbid-component-props` |
| 보라-파랑 그라데이션 배경, 글래스모피즘, 의미 없는 장식 카드 | 단색 배경 + 구획선 | 시각 검수(`ui-review.md`) |
| 제목마다 이모지·장식 아이콘 | 텍스트, 의미 있는 아이콘만 | 시각 검수 |
| 모든 요소를 카드로 감싸기, 과한 그림자·둥근 모서리 | 정보 위계는 간격·글자 크기로 | 시각 검수 |
| 프로덕트 코드의 `useEffect`로 파생 상태 동기화, 임의 `setTimeout` 대기 | `<파생 값 계산 / 데이터 패칭 훅 / 애니메이션 API>` | ESLint `no-restricted-syntax` |
| 접근성 누락(레이블 없는 입력, 클릭 가능한 `div`) | 시맨틱 요소·`aria-*` | `eslint-plugin-jsx-a11y` |

## 4. 2층 강제 가이드 (harness.conf 연결 예시)
```bash
LINT_CMD="npx eslint . && npx tsc --noEmit"
ARCH_CHECK_CMD="npx depcruise src --config .dependency-cruiser.cjs"   # 예) features/* → ui/* 만 허용, ui/* → features/* 금지
```
`eslint.config.js` 발췌 — 오류 메시지에 **금지 이유와 대안**을 적는다(에이전트가 메시지를 읽고 원인을 고친다):
```js
import jsxA11y from "eslint-plugin-jsx-a11y";
export default [
  jsxA11y.flatConfigs.recommended,
  {
    files: ["src/**/*.{ts,tsx}"],
    ignores: ["src/ui/**", "**/*.test.*"],
    rules: {
      "no-restricted-syntax": ["error",
        { selector: "CallExpression[callee.name='useEffect']",
          message: "프로덕트 코드에서 useEffect 금지 — 파생 상태는 렌더 중 계산, 데이터는 <데이터 훅>, 구독은 src/ui의 훅을 쓴다 (docs/design-system.md 3절)" },
        { selector: "CallExpression[callee.name='setTimeout']",
          message: "임의 setTimeout 대기 금지 — 상태 전환은 이벤트·Promise로, 애니메이션은 CSS transition을 쓴다" },
        { selector: "Literal[value=/#[0-9a-fA-F]{3,8}\\b|\\[#|-\\[[0-9]+px\\]/]",
          message: "토큰 밖 색·Tailwind 임의값 금지 — docs/design-system.md 1절 토큰을 쓴다" },
      ],
      "react/forbid-dom-props": ["error", { forbid: [{ propName: "style", message: "인라인 style 금지 — 클래스·토큰을 쓴다" }] }],
    },
  },
];
```

## 5. 시각 증거
- `scripts/smoke.d/10-ui-visual.sh`(packs/ui)가 스모크 때 데스크톱(1440x900)·모바일(390x844) 스크린샷과 콘솔 오류·5xx 0건을 남긴다. 페이지 목록은 `harness.conf`의 `UI_PATHS`.
- 검수는 `.harness/templates/ui-review.md`를 따른다(메인 세션이 이미지를 직접 보거나 `dispatch.sh task UIREV`).
