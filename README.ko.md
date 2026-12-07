<p align="center">
  <img src="Resources/Assets.xcassets/AppIcon.appiconset/icon_256.png" alt="Who Ate My Space 앱 아이콘" width="128" height="128">
</p>

<h1 align="center">Who Ate My Space</h1>

> 🇬🇧 For English, see [README.md](README.md).

macOS용 디스크 사용량 시각화 도구 — Windows의 [SpaceSniffer](https://www.uderzo.it/main_products/space_sniffer/)에서 영감을 받은 네이티브 SwiftUI 앱.

폴더나 볼륨을 스캔해 파일/폴더를 **용량에 비례하는 트리맵(treemap)** 으로 보여줍니다. 무엇이 디스크를 잡아먹는지 한눈에 확인하고, 바로 휴지통으로 정리할 수 있습니다. [분석 결과를 AI 에이전트에게 전달해](#ai-에이전트에게-무엇을-지울지-물어보기) 무엇을 지워도 되는지 물어볼 수도 있습니다.

![Who Ate My Space 스크린샷 — 루트(/) 스캔 결과](docs/screenshot.png)

> 루트(`/`)를 스캔하고 **내보내기** 메뉴를 연 모습. 폴더 헤더에 이름·용량이 표시되고, 파일은 타입별 색상으로 채워집니다.
> (예: 자홍 = 디스크 이미지 `rootfs.img`, 주황 = 압축 파일 `Other.zip`)
>
> 총용량(629.94 GB)이 디스크 용량(494.38 GB)보다 큰 것은 `/Volumes` 아래에 마운트된 외장 드라이브까지 함께 스캔했기 때문입니다. [용량 집계 방식](#용량-집계-방식)을 참고하세요.

## 주요 기능

- 폴더/볼륨 병렬 재귀 스캔 (디스크 할당 용량 기준, `du`와 유사)
- 공유된 저장 공간은 한 번만 집계: firmlink, 이중 마운트, 그래프트된 디스크 이미지, APFS 클론, 하드링크 ([자세히](#용량-집계-방식))
- Squarified 트리맵 렌더링 (SwiftUI Canvas)
- 파일 타입별 색상 + 범례
- 두 단계 탐색: 폴더 클릭으로 확대(zoom-in), 브레드크럼/한 단계 위 버튼으로 축소
- hover 시 경로/용량 표시, 하이라이트
- 우클릭 메뉴: Finder에서 보기 / 열기 / 여기로 확대 / 경로 복사 / 휴지통으로 이동
- 볼륨 여유·전체 용량 표시
- **AI용 내보내기**: 미리 작성된 질문과 리포트를 함께 복사하거나, 리포트를 Markdown / JSON으로 저장 ([사용법](#ai-에이전트에게-무엇을-지울지-물어보기))
- **시스템 설정 → 저장 공간** 으로 바로 가는 버튼
- 영어 / 한국어 로컬라이즈 (시스템 언어를 따름)

## 설치

1. [최신 릴리스](https://github.com/dev-jonghoonpark/who-ate-my-space/releases/latest)에서 `WhoAteMySpace.dmg`를 받아 열고, 앱을 응용 프로그램 폴더로 드래그합니다.
2. **ad-hoc 서명만 되어 있고 공증은 받지 않은** 빌드입니다. 처음 실행할 때는 앱을 우클릭 → **열기** → **열기**를 눌러 Gatekeeper를 통과하세요.

배포된 빌드는 macOS 13 (Ventura) 이상의 Apple Silicon(arm64) Mac에서 실행됩니다. 직접 빌드하려면 [빌드 & 실행](#빌드--실행)을 참고하세요.

## AI 에이전트에게 무엇을 지울지 물어보기

트리맵을 보면 *무엇이* 용량을 차지하는지 알 수 있지만, 지워도 되는지는 알기 어렵습니다. **내보내기** 메뉴를 쓰면 스캔 결과를 AI 채팅이나 에이전트에게 전달하기 좋은 리포트로 정리할 수 있습니다.

1. 폴더를 스캔합니다. 일부만 물어보려면 해당 폴더로 확대하세요. 리포트에는 **현재 보고 있는 폴더**의 내용이 담깁니다.
2. 상단 바의 **내보내기**에서 원하는 항목을 고릅니다.

   | 메뉴 | 결과 | 용도 |
   | --- | --- | --- |
   | **AI 질문 복사** | 미리 작성된 질문 + Markdown 리포트를 클립보드에 복사 | AI 채팅이나 에이전트에 바로 붙여 넣기 |
   | **Markdown으로 저장…** | `disk-usage-<날짜>.md` (리포트만) | 채팅에 첨부하거나, 파일을 읽을 수 있는 에이전트에게 전달 |
   | **JSON으로 저장…** | `disk-usage-<날짜>.json` (리포트만) | 스크립트나 다른 도구에서 사용 |

3. 복사한 내용을 붙여 넣거나, 저장한 파일을 질문과 함께 에이전트에게 전달합니다.

미리 작성된 질문은 앱 언어(한국어 또는 영어)로 복사되며, AI에게 다음을 요청합니다.

- 삭제해도 안전한 항목을 확보되는 용량이 큰 순서로 추천
- 항목마다 무엇인지, 삭제하면 어떤 영향이 있는지, 가장 안전한 삭제 방법은 무엇인지 설명
- 시스템 파일이나 확실하지 않은 항목은 삭제를 권하지 말고 "삭제 전 확인 필요"로 따로 정리

저장한 파일에는 **이 질문이 들어 있지 않으므로** 직접 질문을 덧붙여야 합니다. 예를 들면 다음과 같습니다.

> `disk-usage-2026-11-30.md`를 읽고, 다시 생성할 수 있는 개발용 캐시와 빌드 산출물을 찾아줘. 용량이 큰 순서로 가장 안전한 정리 방법과 함께 알려줘. 아무것도 삭제하지는 마.

### 리포트에 담기는 내용

전체 스캔 결과에는 항목이 수백만 개 있을 수 있어서, AI 대화에 넣을 수 있는 크기로 줄입니다.

- **용량이 큰 항목을 최대 1,500개**까지 나열합니다. 기준 용량은 폴더 크기의 0.05%(최소 1MB)에서 시작하며, 목록이 한도 안에 들어올 때까지 두 배씩 올립니다.
- 나열된 항목이 있는 폴더에서는 나머지를 `(N smaller items)`로 묶어 합계 용량과 함께 표시합니다. JSON에는 작은 항목이 있는 모든 폴더의 합계가 들어갑니다.
- 디스크 할당 용량, 볼륨의 전체·여유 용량(확인할 수 있는 경우), **파일의 최종 수정일**이 들어갑니다. 폴더의 수정일로는 안에 있는 파일을 쓰고 있는지 알 수 없어서 폴더에는 날짜를 넣지 않습니다.
- 앱이 읽지 못한 폴더에는 `[partially scanned: permission denied]`가 표시됩니다(JSON에서는 `incomplete`).

Markdown 리포트의 트리는 다음과 같은 형태입니다(가상의 데이터). 리포트 본문은 앱 언어와 관계없이 영어로 작성됩니다.

```
  120.5 GB              /Users/me/
   42.1 GB                Library/
   31.9 GB                  Containers/
   31.9 GB  2026-11-20        Docker.raw
   10.2 GB                  (84 smaller items)
    8.4 GB  2025-03-02    old-backup.zip
     70 GB                (312 smaller items)
```

### 공유하기 전에

- **리포트에는 파일·폴더의 이름과 경로가 들어 있어** 사용자 이름, 프로젝트명, 고객사명 등이 드러날 수 있습니다. 앱이 리포트를 전송하지는 않지만, 리포트를 붙여 넣거나 첨부하면 사용 중인 AI 서비스로 전달됩니다. 먼저 내용을 확인하거나, 더 좁은 폴더로 확대한 뒤 내보내세요.
- **삭제하기 전에 AI의 답변을 직접 확인하세요.** AI는 파일 내용이 아니라 이름, 용량, 날짜만 보고 판단하므로 틀릴 수 있습니다. 명령을 실행할 수 있는 에이전트라면 승인 없이 아무것도 삭제하지 말라고 지시하세요.

## 용량 집계 방식

용량은 디스크에 할당된 크기를 기준으로 합니다. macOS에서는 같은 저장 공간이 여러 위치에 나타날 수 있어, 다음과 같이 중복 집계를 막습니다.

- **Firmlink**: `/Users`, `/Applications` 같은 폴더를 `/System/Volumes/Data` 아래에서 다시 스캔하지 않습니다.
- **이중 마운트**: 두 곳에 마운트된 볼륨은 한 번만 스캔합니다.
- **그래프트된 디스크 이미지** (`Preboot/Cryptexes`): 이미지 파일이 이미 집계되므로 건너뜁니다.
- **APFS 클론**: 처음 찾은 파일은 전체 용량으로, 이후에 찾은 클론은 공유하지 않는 블록만 집계합니다. 그래서 Finder에서 복제한 파일의 용량이 0에 가깝게 표시될 수 있습니다.
- **하드링크**: 처음 찾은 링크는 전체 용량으로, 나머지는 0으로 집계합니다(예: pnpm 저장소).

스캔하는 폴더 안에 마운트된 다른 볼륨(예: `/Volumes` 아래의 외장 드라이브)도 함께 스캔합니다. 그래서 `/`를 스캔하면 총용량이 시동 디스크보다 크게 나올 수 있습니다.

스캔하는 폴더 안의 심볼릭 링크는 따라가지 않습니다. 심볼릭 링크를 통해 폴더를 선택하면 실제 폴더를 스캔합니다.

따라서 클론이나 하드링크에 표시된 용량은 삭제했을 때 실제로 확보되는 공간과 다를 수 있습니다.

## 실시간이 아닙니다 — 갱신하려면 다시 스캔

트리맵은 **스캔 시점의 스냅샷**이며 실시간 화면이 아닙니다. 스캔 이후 디스크에서 파일이 바뀌어도(Finder에서 삭제, 다운로드 완료, 빌드 산출물 생성 등) 트리맵은 **자동으로 갱신되지 않습니다.**

현재 상태를 보려면 툴바의 **다시 스캔**(↻) 버튼을 누르세요 — 같은 루트로 스캔을 다시 실행합니다. 단, 앱 안에서 항목을 휴지통으로 보낸 경우에는 앱이 그 변경을 알고 있으므로 트리맵이 즉시 갱신됩니다. 그 외의 변경은 다시 스캔이 필요합니다.

## 빌드 요구 사항

- macOS 13 (Ventura) 이상
- Xcode 15+
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)

## 빌드 & 실행

```bash
# 1) Xcode 프로젝트 생성
xcodegen generate

# 2-a) Xcode에서 열어 실행
open WhoAteMySpace.xcodeproj
#     → "My Mac" 타깃 선택 후 Run (⌘R)

# 2-b) 또는 커맨드라인 빌드
xcodebuild -scheme WhoAteMySpace -configuration Debug build

# 테스트
xcodebuild -scheme WhoAteMySpace -destination 'platform=macOS' test
```

## 권한 — 전체 디스크 접근, 허용해도 안전합니다

이 앱은 비샌드박스로 동작합니다. `폴더 선택`으로 고른 폴더는 추가 권한 없이 스캔되지만,
**시스템 보호 영역(다른 사용자 폴더, 일부 시스템 경로 등)** 까지 스캔하려면 전체 디스크 접근 권한이 필요합니다.

> 시스템 설정 → 개인정보 보호 및 보안 → **전체 디스크 접근 권한** → `WhoAteMySpace.app` 추가

**모든 저장소/디스크 권한을 허용해도 안전합니다.** 이 앱은 트리맵을 그리기 위해 파일·폴더의 이름, 용량 등 메타데이터를 읽으며, 파일 내용은 읽지 않습니다. 내보낼 때는 리포트에 나열되는 파일의 최종 수정일도 읽습니다. **프로젝트에 네트워크 코드가 전혀 없습니다** — 앱이 기기 밖으로 무언가를 업로드하거나 전송하지 않습니다. 소켓을 열지도, HTTP 요청을 보내지도 않으며, 분석/원격 수집(telemetry)도 없습니다. 파일에 대한 동작은 사용자가 직접 실행할 때만 이루어집니다: Finder에서 보기, 열기, 경로 복사, 휴지통으로 이동(실행 전 확인). **내보내기**는 리포트를 클립보드에 복사하거나 선택한 위치에 저장하기만 하며, [리포트 공유](#공유하기-전에) 여부는 사용자가 결정합니다. 오픈소스이므로 모든 파일 작업을 직접 확인할 수 있습니다 —
[`FileActions.swift`](Sources/WhoAteMySpace/Utilities/FileActions.swift),
[`DiskScanner.swift`](Sources/WhoAteMySpace/Scanner/DiskScanner.swift),
[`AnalysisExport.swift`](Sources/WhoAteMySpace/Utilities/AnalysisExport.swift) 참고.

권한이 없으면 접근 불가 항목은 건너뛰고 계속 진행합니다.

## 배포 (App Store 외부 — dmg)

App Store가 아닌 외부 배포는 **Developer ID 서명 + 공증(notarization)** 이 필요합니다.
(Apple Developer Program 멤버십 $99/년 필요.)

```bash
# 1) Release 빌드 → .app 산출
xcodebuild -scheme WhoAteMySpace -configuration Release \
  -derivedDataPath build clean build

APP="build/Build/Products/Release/WhoAteMySpace.app"

# 2) Developer ID Application 인증서로 서명 (Hardened Runtime 포함)
codesign --force --deep --options runtime \
  --sign "Developer ID Application: YOUR NAME (TEAMID)" "$APP"

# 3) dmg 패키징
hdiutil create -volname "Who Ate My Space" -srcfolder "$APP" \
  -ov -format UDZO WhoAteMySpace.dmg

# 4) 공증 (앱 암호 또는 키체인 프로파일 사용)
xcrun notarytool submit WhoAteMySpace.dmg \
  --apple-id "you@example.com" --team-id "TEAMID" \
  --password "APP_SPECIFIC_PASSWORD" --wait

# 5) 공증 티켓 첨부 (stapling)
xcrun stapler staple WhoAteMySpace.dmg
```

검증:

```bash
spctl -a -vvv -t install WhoAteMySpace.dmg   # Gatekeeper 통과 확인
codesign -dvvv "$APP"                          # 서명/런타임 확인
```

> Apple Developer 계정이 없으면 개발용 서명으로 로컬 실행까지만 가능합니다.
> 이 경우 dmg를 받은 사용자는 첫 실행 시 우클릭 → "열기"로 Gatekeeper를 우회해야 합니다.

## 다국어 (i18n)

UI는 **영어와 한국어**를 제공하며 시스템 언어를 따릅니다. 문자열은 `.lproj` 번들에 들어 있습니다:

```
Resources/
├── en.lproj/   Localizable.strings · InfoPlist.strings
└── ko.lproj/   Localizable.strings · InfoPlist.strings
```

언어를 추가하려면 번역한 `Localizable.strings` / `InfoPlist.strings`를 담은 `<언어>.lproj` 디렉토리를 만들고, 그 경로를 `project.yml`에 `resources` 빌드 페이즈로 추가한 뒤, `Resources/Info.plist`의 `CFBundleLocalizations`에 언어 코드를 등록하세요.

## 구조

```
Sources/WhoAteMySpace/
├── App/         앱 엔트리 + 최상위 레이아웃
├── Models/      FileNode (트리 노드)
├── Scanner/     DiskScanner (병렬 재귀 스캔)
├── Treemap/     TreemapLayout (squarified) + TreemapRect
├── Views/       TreemapView / Breadcrumb / Legend / ScanProgress
├── ViewModels/  ScanViewModel (상태/네비게이션/파일 작업)
└── Utilities/   AnalysisExport (AI / Markdown / JSON 리포트) / FileColor / FileActions / ByteFormatter

Resources/       앱 아이콘(Assets.xcassets), 다국어 문자열, Info.plist, entitlements
Scripts/         make-icon.swift (1024×1024 앱 아이콘을 그리는 스크립트)
Tests/           단위 테스트 (스캐너, 리포트, 뷰 모델, 모델, 트리맵 레이아웃)
```

## 한계 / 후속

- 필터/검색(크기·확장자·날짜), 제외 패턴
- 실시간 모니터링, 다중 볼륨, 스냅샷 비교
- Quick Look 미리보기
- 같은 볼륨만 스캔하는 옵션(스캔 폴더 안에 마운트된 다른 볼륨 제외)

## 라이선스

[MIT License](LICENSE)로 배포됩니다. © 2026 Jonghoon Park.

## 후원

도움이 되었다면 프로젝트를 후원해 주세요:

<a href="https://github.com/sponsors/dev-jonghoonpark"><img src="https://raw.githubusercontent.com/dev-jonghoonpark/github-style-button-image-generator/refs/heads/main/example/sponsor-button.png" alt="Sponsor" height="32"></a>
