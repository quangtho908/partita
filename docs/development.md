# Development

## Setup

```sh
git clone https://github.com/quangtho908/partita.git && cd partita
scripts/dev.sh build
scripts/dev.sh test
```

Toolchain: Swift 6 (đã kiểm tra với Swift 6.4, Xcode 27). Mở `Package.swift` bằng Xcode để debug UI.

## Cấu trúc

```
Sources/PartitaCore/   domain models, Kafka client layer (không import UI)
Sources/PartitaApp/    SwiftUI app (@main), chỉ phụ thuộc Core
Tests/PartitaCoreTests Swift Testing
scripts/dev.sh              build | test | run | deps | itest
Sources/PartitaKafka/  LiveKafkaClient trên librdkafka (chỉ target này thấy CRdKafka)
vendor/                     librdkafka + OpenSSL tĩnh (git-ignored, do scripts/build-deps.sh tạo)
```

## Kafka thật (T60)

- `scripts/dev.sh deps` build `vendor/` một lần (~5 phút, arm64). Không có `vendor/`: `Package.swift` bỏ target `CRdKafka`/`PartitaKafka`/`PartitaKafkaTests`, Core/UI vẫn build và test; app chỉ chạy demo (kết nối thật báo lỗi rõ ràng). `scripts/dev.sh` luôn gọi `swift` với `--manifest-cache none` vì cache manifest của SwiftPM không biết `vendor/` thay đổi; khi chạy `swift` trực tiếp sau khi thêm/xoá `vendor/`, thêm cờ đó một lần.
- App mặc định nói chuyện với broker thật. `PARTITA_DEMO=1` chuyển sang cluster demo (Fake); `PARTITA_DATABASE=/đường/dẫn.sqlite` dùng DB riêng.
- `scripts/dev.sh itest` chạy test tích hợp với broker `localhost:9092` (đổi bằng `PARTITA_ITEST_BOOTSTRAP`); chỉ tạo/xoá topic `partita-itest-*`. `swift test` thường bỏ qua chúng. `LiveHardeningTests` (T61): stress 20 s trên một client, vòng connect/disconnect, cancel-storm, idle expiry của `ClusterSession`, bảng lỗi thật → `userMessage`, `ClientConnectionTester` thật; thêm `PARTITA_ITEST_SCALE=1` để chạy bài 300 topic + 60 s idle (tạo tối đa 300 topic `partita-itest-scale-*`, xoá hết sau đó). Target test Kafka phụ thuộc thêm `PartitaUI` cho các bài này.
- Giới hạn đã biết: `ClientConnectionTester` chờ client trả về nên bị chặn trên bởi timeout của chính client (10 s); SASL trên listener plaintext hiện báo "Can't reach".
- `fetchMessages` mở consumer riêng cho mỗi lần đọc (chỉ `assign`, không subscribe/commit, group.id giả `partita-noop-*`), đóng ngay khi xong/huỷ; đọc trên thread riêng, poll lát 100 ms, buffer stream 256 tin (đầy thì dừng poll). `latest(N)` nhiều partition: giữ N tin mới nhất theo timestamp rồi trả theo (partition, offset). `PARTITA_ITEST_READ_TOPIC=<topic>` cho itest đọc (không ghi) một topic có sẵn.
- Nhóm (chỉ đọc): `listGroups` = một `rd_kafka_list_groups` (có member count, lọc `protocol_type` ∈ {consumer, rỗng}); `describeGroup` = DescribeConsumerGroups + ListConsumerGroupOffsets + 2 ListOffsets gộp (earliest/latest cho mọi partition một lần; `describeTopic` cũng dùng ListOffsets gộp). Group broker báo `Dead` không member → `clusterError(code: 69)` (`isUnknownGroup`). Các call admin chạy tuần tự trên executor của actor nên gọi song song an toàn. Itest chỉ join/commit/xoá group `partita-itest-g-*` của chính nó.
- Mọi lời gọi C chặn đều chạy trên queue riêng của `LiveKafkaClient`, có timeout (mặc định 10 s); mỗi đối tượng C có wrapper RAII và được đếm trong `ResourceCounters` (test phát hiện rò rỉ).

## Đóng gói (T63a)

- `scripts/package.sh` build release và lắp `dist/Partita.app` (git-ignored): `Contents/MacOS/Partita`, `Info.plist`, `AppIcon.icns`, `PkgInfo`, `LICENSE`, `THIRD_PARTY_NOTICES.txt`, `PrivacyInfo.xcprivacy`; ký **ad-hoc** (`codesign -s -`) với hardened runtime + `scripts/Partita.entitlements`. Cần `vendor/` (`scripts/dev.sh deps`). Phiên bản lấy từ file `VERSION`, build = số commit của nhánh hiện tại. Biến môi trường: `BUNDLE_ID` (mặc định `com.thtsolution.partita`, App ID đã đăng ký), `ICON_PNG` (PNG 1024×1024; mặc định là `resources/AppIcon-1024.png`, icon thật của người dùng; nền ngoài tile đã được làm trong suốt), `ARCHS`.
- Universal (arm64 + x86_64): `ARCHS="arm64 x86_64" scripts/dev.sh deps` build OpenSSL + librdkafka cho từng kiến trúc (`vendor/arch-<arch>/`, x86_64 cross-compile bằng `-arch`; configure chạy dưới Rosetta nên máy phải đã có Rosetta — script không cài) rồi `lipo` thành `.a` fat ở `vendor/install*/lib`, nên `Package.swift` không đổi. Sau đó `ARCHS="arm64 x86_64" scripts/package.sh` ra app universal. Chạy `deps` không đặt ARCHS sẽ build lại chỉ arm64 (stamp khác). SwiftPM in cảnh báo của toolchain "x86_64 architecture is deprecated" (không phải cảnh báo của code). Lần đầu build từ đầu mất vài phút mỗi kiến trúc.
- Chữ ký ad-hoc **không** qua được Gatekeeper trên máy khác (`spctl` báo rejected là bình thường). Mở bản ad-hoc/chưa notarize: chuột phải vào app → Open (lần đầu), hoặc `xattr -dr com.apple.quarantine dist/Partita.app` nếu file đã tải về. Bản build local không có cờ quarantine nên mở thẳng được.
- Entitlements bản Developer ID: **hardened runtime, không App Sandbox, không ngoại lệ nào** (bản Mac App Store có file riêng, xem mục dưới; D10). Sandbox sẽ làm hỏng hành vi login keychain đã kiểm ở T11, nên bản Developer ID không bật. librdkafka + OpenSSL link tĩnh (không dlopen/JIT), client mạng ngoài sandbox không cần entitlement. Thêm khoá vào file entitlements chỉ khi có lý do, ghi ngay cạnh khoá đó.
- Tự kiểm bản đã đóng gói (không mở UI, in PASS/FAIL, exit 0/1): `PARTITA_SELFTEST=keychain dist/Partita.app/Contents/MacOS/Partita` (lưu/đọc/thay/xoá một item với service tạm `partita-selftest-<uuid>`, không đụng item nào khác; bản App Store dùng Keychain data-protection), `PARTITA_SELFTEST=kafka` (connect `localhost:9092` hoặc `PARTITA_SELFTEST_BOOTSTRAP`, chỉ đọc metadata) và `PARTITA_SELFTEST=ca` (đọc được CA bundle `/etc/ssl/cert.pem` mà profile SSL dùng không, đếm số certificate).
- Ký thật + notarize (do **chủ app** chạy, cần tài khoản Apple Developer; script không đọc/lưu credential):
  1. Một lần: tạo profile notary trong Keychain: `xcrun notarytool store-credentials partita-notary --apple-id <email> --team-id <TEAMID>` (hỏi app-specific password; tạo ở appleid.apple.com), hoặc dùng API key (`--key`, `--key-id`, `--issuer`).
  2. `scripts/package.sh` (build với bundle id mặc định `com.thtsolution.partita`; đặt `BUNDLE_ID` để đổi).
  3. `DEVELOPER_ID_APPLICATION="Developer ID Application: Tên Bạn (TEAMID)" NOTARY_PROFILE=partita-notary scripts/sign-and-notarize.sh` (thêm `MAKE_DMG=1` để tạo dmg; `DRY_RUN=1` chỉ in các lệnh). Script từ chối chạy thiếu biến, hoặc khi `BUNDLE_ID` là id cũ (`dev.kafkamanager.app`, hoặc `com.thtsolution.kafkamanager` trước khi đổi tên, D9) / khác id trong app (`BUNDLE_ID` mặc định như package.sh). Các bước: codesign (hardened runtime + timestamp + entitlements) → verify → `ditto` zip → `notarytool submit --wait` → `stapler staple` → `spctl`.
  4. Nếu Apple từ chối: `xcrun notarytool log <submission-id> --keychain-profile partita-notary`.
  Lưu ý: dmg do script tạo được ký nhưng không notarize riêng (app bên trong đã có ticket đính kèm).
- `scripts/lib/app-bundle.sh` (source, không chạy riêng): build release + lắp `.app` chưa ký, dùng chung cho `package.sh` và `package-mas.sh` (một chỗ duy nhất có Info.plist).
- Privacy manifest `resources/PrivacyInfo.xcprivacy` (cả hai bản): không tracking, không thu thập dữ liệu; required-reason API của code Swift: `UserDefaults` (`CA92.1`, `LegacyMigration.swift`). Thêm dùng API thuộc danh sách required-reason của Apple (UserDefaults, file timestamp, system boot time, disk space, active keyboards) → cập nhật file này.

## Mac App Store (T81, D10)

- Cờ biên dịch `APP_STORE` (`swift build -Xswiftc -DAPP_STORE`, chỉ `package-mas.sh` bật; không đổi `Package.swift`). Khác bản thường đúng hai chỗ trong `AppEnvironment`: Keychain **data-protection** (`KeychainSecretStore(useDataProtectionKeychain: true)`) và **không** legacy migration (sandbox không thấy file/item Keychain của bản cũ). Build ra thư mục riêng `.build/app-store`.
- Entitlements `scripts/Partita-MAS.entitlements`: `app-sandbox` + `network.client`. Script chèn `com.apple.application-identifier` = `<TEAM_ID>.<BUNDLE_ID>` và `com.apple.developer.team-identifier` vào bản sinh tạm lúc ký; repo không chứa team id. Không commit provisioning profile (`*.provisionprofile` đã git-ignore).
- Trong sandbox: profile nằm ở `~/Library/Containers/com.thtsolution.partita/Data/Library/Application Support/Partita/partita.sqlite`; `/etc/ssl/cert.pem` đọc được (kiểm bằng `PARTITA_SELFTEST=ca` trên bản sandbox ad-hoc, 2026-11-28), nên `ssl.ca.location` không đổi.
- Thử local (không cần tài khoản Apple): `ADHOC=1 ARCHS=arm64 scripts/package-mas.sh` → `dist/Partita.app` sandbox ký ad-hoc, không pkg. Mọi thứ chạy trừ Keychain data-protection (báo `-34018` khi chưa ký thật), nên profile SASL không lưu được mật khẩu trong bản này.
- Bản upload (do **chủ app** chạy):
  1. Một lần trên developer.apple.com: App ID `com.thtsolution.partita`, certificate **Apple Distribution** + **Mac Installer Distribution**, provisioning profile loại *Mac App Store* cho App ID đó; record app trên App Store Connect.
  2. `TEAM_ID=<TEAMID> APPLE_DISTRIBUTION="Apple Distribution: Tên Bạn (TEAMID)" MAC_INSTALLER_DISTRIBUTION="3rd Party Mac Developer Installer: Tên Bạn (TEAMID)" PROVISIONING_PROFILE=<đường dẫn .provisionprofile> scripts/package-mas.sh` (`DRY_RUN=1` chỉ in lệnh). Thiếu biến → từ chối; `BUNDLE_ID` là id cũ, hoặc app id/team trong profile khác `TEAM_ID.BUNDLE_ID` → từ chối. Các bước: kiểm profile → build `-DAPP_STORE` (`ARCHS` mặc định `arm64 x86_64`) → lắp app (+ `ITSAppUsesNonExemptEncryption` từ `NON_EXEMPT_ENCRYPTION`, mặc định `false`) → chép profile thành `Contents/embedded.provisionprofile` → codesign (hardened runtime + timestamp + entitlements sinh ra) → verify → `productbuild --component … /Applications --sign` → `pkgutil --check-signature`. Kết quả `dist/Partita-<version>.pkg`, upload bằng Transporter.
  Trước khi ký, script xoá mọi extended attribute trong app (`xattr -cr`, cả bản ADHOC và `package.sh`): profile tải bằng trình duyệt mang `com.apple.quarantine`, và App Store Connect từ chối gói có file bị quarantine (ITMS-91109).
  3. Sau khi ký thật, kiểm Keychain trong sandbox: cài/chạy bản đã ký với `PARTITA_SELFTEST=keychain` (bản ad-hoc không kiểm được).
  `ITSAppUsesNonExemptEncryption=false`: app chỉ dùng TLS chuẩn cho kết nối; chủ app tự xác nhận khi trả lời export compliance.
- App Review không có broker: **File > Open Demo Cluster** hoặc nút **Open Demo Cluster** ở màn danh sách trống mở cluster demo (dữ liệu mẫu trong bộ nhớ, ghi được, không mạng, không SQLite, không Keychain). Ghi chú cho reviewer nên nhắc đường này.

## Quy ước

- Swift 6 strict concurrency: model là `Sendable`; mọi I/O Kafka đi qua actor, không chạy trên main actor.
- View model: `@Observable` + `@MainActor`, chỉ gọi service trong Core.
- SwiftUI trước; AppKit (`NSViewRepresentable`) chỉ khi SwiftUI không làm được (vd. bảng message rất lớn).
- Test dùng Swift Testing (`import Testing`, `@Test`, `#expect`), không dùng XCTest.
- Mọi gốc của một cột hoặc tab (list, detail, tab trong detail, cột giữa của shell) phải gọi `.topAlignedColumn()` (Shared/TopAlignedColumn.swift); nếu không, nội dung không giãn (empty state, placeholder) bị căn giữa theo chiều dọc. Chỉ placeholder thuần (`ContentUnavailableView`) mới được ở giữa. Kiểm bằng AX: y của phần tử đầu tiên phải sát đỉnh cột ở cửa sổ cao lẫn thấp.
- Hướng dẫn SwiftUI chi tiết: skill `swiftui-macos` trong `.claude/skills/`.

## Kafka local để thử

Chạy broker đơn lẻ bằng Docker (chưa có sẵn trong repo; dự kiến đặt ở `tools/` của workspace):

```sh
docker run -d --name kafka -p 9092:9092 apache/kafka:latest
```

Bootstrap server: `localhost:9092`.

## Deployment target

**macOS 14 (Sonoma) là mức tối thiểu** (`Package.swift`: `.macOS(.v14)`), chốt 2026-10-31 để hỗ trợ máy cũ. Build bằng toolchain mới nhất nhưng không được vô tình phụ thuộc API mới hơn.

Skill `swiftui-macos` nhắm macOS 26 / Swift 6.2, nên khi áp dụng skill:
- API chỉ có từ macOS 15/26 (ví dụ `Observations {}`, `UtilityWindow`, một số kiểu window/toolbar/`Table` mới) **không dùng trực tiếp**. Nếu thật sự cần: bọc `if #available(macOS NN, *)` / `@available` **và** có đường dự phòng chạy được trên macOS 14.
- `@Observable`, `NavigationSplitView`, `Table`, Swift Testing, `MenuBarExtra` dùng được trên 14.
- Vì SDK mới không báo lỗi khi gọi API mới mà thiếu guard trên target 14 chỉ ở một số trường hợp, coder phải kiểm tra từng API lạ trong tài liệu (mục *Availability*), không dựa vào việc build qua.
- Nếu skill khuyên một pattern của 26 mà 14 không có, ghi rõ trong báo cáo mục "Ngoại lệ có chủ ý" cách đã thay thế.

## Chạy với database tạm

Để không đụng profile thật: `PARTITA_DATABASE=/tmp/x.sqlite swift run Partita` (chỉ dùng khi phát triển/test, không dành cho người dùng).

Demo cluster mở từ UI (**File > Open Demo Cluster**, hoặc nút ở danh sách trống) có ở mọi bản: profile dành riêng `ClusterConnection.demo` (id cố định) không lưu vào SQLite, không có secret; `DemoRouting` cho nó đi tới một `FakeKafkaClient` duy nhất suốt phiên chạy (ghi được, mất khi thoát app). Chuột phải → Close Demo để đóng. `PARTITA_DEMO=1` vẫn biến mọi profile thành demo như cũ.

Dữ liệu demo hiện có 200 topic. Để thử hiệu năng với cluster lớn: `PARTITA_DEMO_TOPICS=5000 swift run Partita` (1–20000; giá trị khác bị bỏ qua; chỉ dùng khi phát triển).

Số message mỗi partition của dữ liệu demo mặc định là 30. Để thử fetch lớn: `PARTITA_DEMO_MESSAGES=3400 swift run Partita` (1–5000; giá trị khác bị bỏ qua; chỉ dùng khi phát triển).

## Đóng gói

Xem mục "Đóng gói (T63a)" (Developer ID) và "Mac App Store (T81, D10)" ở trên; không cần Xcode project.
