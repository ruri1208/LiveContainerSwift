LiveContainerSwift

A lightweight iOS IPA container built with SwiftUI.

English · 繁體中文 · 简体中文 · 日本語

⸻

English

LiveContainerSwift is a lightweight iOS IPA container that allows users to import, sign, manage, and launch guest applications directly on their devices.

Features

* Import and manage IPA applications.
* Install multiple copies of the same Guest App, each with a different custom Bundle ID.
* Sign applications using P12 certificates.
* Securely store signing credentials in iOS Keychain.
* Use the container’s embedded provisioning profile.
* Launch guest applications directly.
* Dynamically load and manage external tweaks.
* Clear Guest App UserDefaults independently.
* Manage application storage and cache files.
* Modern SwiftUI interface.
* Supports iPhone and iPad.

Requirements

* iOS / iPadOS
* Xcode and Swift
* Valid signing certificate and provisioning profile

Limitations

* Only one guest app session can run at a time.
* Not all applications, extensions, or multiple-instance configurations are supported.
* Tweak compatibility depends on the target application.

Credits

* LiveContainer

License

AGPL-3.0

⸻

繁體中文

LiveContainerSwift 是一款使用 SwiftUI 開發的輕量級 iOS IPA 容器，可直接在裝置上匯入、簽署、管理及啟動 Guest App。

功能

* 匯入及管理 IPA 應用程式。
* 將同一個 Guest App 安裝成多個不同實例，每個實例皆可使用不同的自訂 Bundle ID。
* 使用 P12 憑證簽署應用程式。
* 透過 iOS Keychain 安全儲存簽署憑證。
* 使用容器內嵌的 Provisioning Profile。
* 直接啟動 Guest App。
* 動態載入及管理外部 Tweak。
* 獨立清除 Guest App 的 UserDefaults。
* 管理應用程式儲存空間及快取檔案。
* 現代化 SwiftUI 介面。
* 支援 iPhone 與 iPad。

系統需求

* iOS / iPadOS
* Xcode 與 Swift
* 有效的簽署憑證及 Provisioning Profile

限制

* 同一時間僅能執行一個 Guest App 工作階段。
* 不保證所有應用程式、Extension 或多實例設定都能正常運作。
* Tweak 相容性取決於目標應用程式。

致謝

* LiveContainer

授權

AGPL-3.0

⸻

简体中文

LiveContainerSwift 是一款使用 SwiftUI 开发的轻量级 iOS IPA 容器，可直接在设备上导入、签名、管理和启动 Guest App。

功能

* 导入和管理 IPA 应用程序。
* 将同一个 Guest App 安装为多个不同实例，每个实例都可以使用不同的自定义 Bundle ID。
* 使用 P12 证书签名应用程序。
* 通过 iOS Keychain 安全保存签名凭证。
* 使用容器内嵌的 Provisioning Profile。
* 直接启动 Guest App。
* 动态加载和管理外部 Tweak。
* 独立清除 Guest App 的 UserDefaults。
* 管理应用程序存储空间及缓存文件。
* 现代化 SwiftUI 界面。
* 支持 iPhone 和 iPad。

系统要求

* iOS / iPadOS
* Xcode 和 Swift
* 有效的签名证书及 Provisioning Profile

限制

* 同一时间仅能运行一个 Guest App 会话。
* 不保证所有应用程序、Extension 或多实例配置都能正常运行。
* Tweak 兼容性取决于目标应用程序。

致谢

* LiveContainer

许可证

AGPL-3.0

⸻

日本語

LiveContainerSwift は SwiftUI で開発された軽量な iOS IPA コンテナです。デバイス上で Guest App のインポート、署名、管理、起動ができます。

機能

* IPA アプリのインポートと管理。
* 同じ Guest App を異なるカスタム Bundle ID で複数の独立したインスタンスとしてインストール。
* P12 証明書によるアプリの署名。
* iOS Keychain による署名資格情報の安全な保存。
* コンテナに組み込まれた Provisioning Profile の使用。
* Guest App の直接起動。
* 外部 Tweak の動的読み込みと管理。
* Guest App の UserDefaults を個別に消去。
* アプリのストレージとキャッシュの管理。
* モダンな SwiftUI インターフェース。
* iPhone と iPad に対応。

必要環境

* iOS / iPadOS
* Xcode と Swift
* 有効な署名証明書と Provisioning Profile

制限事項

* 同時に実行できる Guest App セッションは 1 つです。
* すべてのアプリ、Extension、複数インスタンス構成の動作を保証するものではありません。
* Tweak の互換性は対象アプリに依存します。

クレジット

* LiveContainer

ライセンス

AGPL-3.0
