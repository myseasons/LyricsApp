# 가사 앱 (Dynamic Lyrics 클론) - 1차 버전

Spotify에서 재생 중인 곡의 싱크 가사를 앱 화면, 잠금화면, 다이내믹 아일랜드에 보여줘요.
가사는 LRCLIB(무료)에서 가져와요.

## 구조
- `App/` : 앱 본체 (로그인, 가사 엔진, 화면)
- `Widget/` : 잠금화면 · 다이내믹 아일랜드 (Live Activity)
- `Shared/` : 둘이 같이 쓰는 데이터 형식
- `project.yml` : Xcode 프로젝트 설계도 (GitHub에서 XcodeGen이 자동으로 프로젝트를 만듦)
- `.github/workflows/build.yml` : GitHub 클라우드 Mac에서 자동 빌드 → `LyricsApp.ipa` 생성

## 빌드 & 설치 순서
1. 이 폴더를 GitHub 저장소(Public)에 올리기 (GitHub Desktop 사용)
2. 저장소의 **Actions** 탭에서 빌드가 끝날 때까지 기다리기 (5~10분, 초록 체크)
3. 빌드 결과 페이지 아래 **Artifacts**의 `LyricsApp-ipa` 받기 → 압축 풀면 `LyricsApp.ipa`
4. Sideloadly에 `LyricsApp.ipa`를 끌어다 놓고, Apple ID 입력 → **Start**
5. 아이폰: 설정 → 일반 → VPN 및 기기 관리 → 내 Apple ID 신뢰
6. 아이폰: 설정 → 개인정보 보호 및 보안 → 개발자 모드 켜기 (재부팅)

## 처음 실행
1. Client ID 입력 (Spotify 대시보드 → 내 앱 → Settings)
2. Spotify 대시보드 Redirect URIs에 `dynlyrics://callback` 이 있어야 함
3. Spotify로 로그인 → 음악 재생 → 홈으로 나가면 아일랜드에 가사

## 알아둘 점
- 무료 Apple ID는 7일마다 Sideloadly로 다시 설치해야 해요.
- 백그라운드 유지를 위해 소리 없는 오디오를 재생해요(Spotify 소리와 섞여서 문제 없음).
- 앱을 위로 쓸어서 완전히 종료하면 가사 갱신이 멈춰요.
