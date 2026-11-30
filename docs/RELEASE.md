# 출시 체크리스트

코드로 처리한 항목과, 계정·법적 판단이 필요해 직접 해야 하는 항목을 나눴습니다.

## 앱에 반영된 항목

- 앱 안에서 회원 탈퇴: 설정 → 회원 탈퇴. 서버 `delete_my_account()`가 계정과 연결 자료를 지우고, 앱이 게시판 사진과 기기에 보관한 전송 대기 기록·진행 중 기록을 지웁니다.
- 정책 문서 링크: `config/*.json`의 `PRIVACY_POLICY_URL`, `TERMS_URL`, `LOCATION_TERMS_URL`, `SUPPORT_EMAIL`을 채우면 설정 화면에 표시됩니다. 비어 있으면 숨깁니다.
- 오픈소스 라이선스 화면: 설정 → 오픈소스 라이선스.
- Android 출시 번들은 `android/key.properties`에 지정한 업로드 키로 서명합니다. 키 설정이 없으면 번들 빌드가 실패합니다.
- iOS 사진 권한 안내 문구를 게시판 사진 업로드에 맞게 수정했습니다.
- CI: `.github/workflows/ci.yml`이 푸시·PR마다 `flutter analyze`, `flutter test`, SQL 테스트(`scripts/run_sql_tests.sh`)를 실행합니다.

## 직접 해야 하는 항목

### 1. 서버 적용
- `supabase db push --dry-run`으로 운영에 적용할 마이그레이션을 확인합니다. 이전 앱이 사용하는 요청 인자와 응답 필드를 보존하는 서버 변경을 먼저 적용합니다.
- 출시된 이전 빌드와 새 빌드를 같은 검증 서버에서 각각 실행해 로그인·로그아웃, 러닝 저장과 미전송 기록 재전송, 크루 초대, 알림 설정, 게시글·댓글·사진·채팅을 확인합니다. 이전 빌드 위에 새 빌드를 설치해 로그인과 기기 내 기록·설정도 확인합니다. 스토어에 올린 빌드의 소스 커밋과 빌드 번호를 함께 기록해 다음 업데이트 때 같은 버전을 재현합니다.
- 크루 초대, 프로필 사진, 알림 설정은 이전 앱이 보내는 인자로도 호출할 수 있습니다. 기능을 확장할 때는 기존 RPC 이름과 인자를 유지하고 새 인자를 생략해도 기존과 같은 동작을 하게 합니다.

### 2. 출시 키 만들기 (Android, 한 번만)
```powershell
keytool -genkey -v -keystore C:\keys\runspot-upload.jks -keyalg RSA -keysize 2048 -validity 10000 -alias upload
```
`android/key.properties` (저장소에 올리지 않습니다):
```
storePassword=입력한_비밀번호
keyPassword=입력한_비밀번호
keyAlias=upload
storeFile=C:\\keys\\runspot-upload.jks
```
키 파일과 비밀번호를 잃어버리면 앱을 업데이트할 수 없으므로 안전한 곳에 따로 보관합니다. Google Play 앱 서명을 사용하면 이 키는 업로드 키로 쓰입니다.

현재 로컬 업로드 키는 `android/upload-keystore.jks`에 있습니다. `android/key.properties`와 키 파일은 제한된 위치에 함께 백업합니다. `config/release.local.json`에는 모바일 공개 설정과 정책 주소만 넣고 서버용 Gemini·공공데이터·카카오 비밀키는 제외합니다.

출시 빌드:
```powershell
flutter build appbundle --release --dart-define-from-file=config/release.local.json
```

앱 크기 확인(선택): 구글 플레이는 번들에서 기기별로 필요한 부분만 내려보내므로 실제 내려받는 크기는 번들보다 작습니다. 무엇이 큰지 보려면 아래처럼 64비트 폰용 APK를 분석합니다. 결과 파일(`build/flutter_size_*`)은 `flutter pub global run devtools`의 앱 크기 도구에서 열어 볼 수 있습니다.
```powershell
flutter build apk --release --analyze-size --target-platform android-arm64 --dart-define-from-file=config/release.local.json
```
출시 빌드는 Flutter가 기본으로 코드·리소스 축소(R8)와 아이콘 글꼴 줄이기를 합니다. 더 줄이려면 `--obfuscate --split-debug-info=build/symbols`를 붙일 수 있지만, 이때는 Crashlytics에 기호 파일을 따로 올려야 오류 위치가 보입니다.

### 3. 정책 문서
- `docs/privacy-policy-draft.md`는 코드 기준으로 작성한 **초안**입니다. 운영자 정보·보관 기간을 채우고 법률 검토를 받은 뒤 웹에 게시하고 주소를 `PRIVACY_POLICY_URL`에 넣습니다.
- 위치 정보를 다루므로 위치정보법상 **위치기반서비스사업 신고** 대상인지, 위치정보 이용약관·동의가 필요한지 확인합니다.
- 서비스 이용약관(게시판 운영 정책, 신고 처리, 이용 제한 포함)을 준비합니다.

### 4. 스토어 등록 정보
- 스토어에 표시되는 앱 이름을 뜀터로 맞춥니다.
- 앱 아이콘이 Flutter 기본 아이콘인지 확인하고 교체합니다.
- Google Play **데이터 보안** 양식과 App Store **개인정보 라벨**을 초안의 수집 항목과 같게 작성합니다.
- 백그라운드 위치(러닝 측정 중)와 건강 데이터(심박수·칼로리) 사용 목적을 심사 양식에 적습니다. Google Play는 백그라운드 위치 사용 영상을 요구할 수 있습니다.
- 심사용 테스트 계정(이메일 인증·닉네임 완료)을 준비합니다.

### 5. 운영 준비 (권장)
- 오류 수집: Crashlytics 연결 구현 완료. Firebase 콘솔 활성화·출시 실기기 보고 확인이 필요합니다.
- 푸시 알림: 세션별 기기 등록·수신 설정·서버 대기열·화면 이동 구현 완료. FCM 서비스 계정·APNs 설정과 서버 활성화 절차는 `docs/OPERATIONS.md`를 따릅니다.
- 게시판 사진 정리: 24시간이 지난 미사용 사진을 격리 후 제거하는 서버 작업 구현 완료. 작업 비밀 등록과 예약 실행 확인이 필요합니다.

### 구글 플레이 정책 페이지와 심사 계정

공개 방침·웹 탈퇴 요청 페이지의 빌드와 게시, 콘솔 링크 확인, 앱 액세스 입력문은 [구글 플레이 심사 준비](GOOGLE_PLAY_REVIEW.md)를 따릅니다. 운영정책 동의 이력이 없는 계정은 이전 앱에서 게시물·댓글·사진·메시지 쓰기가 제한됩니다. 동의 화면이 포함된 빌드가 스토어에서 업데이트로 제공되는지 확인하고, 미동의 사용자에게 업데이트 경로를 안내합니다.
