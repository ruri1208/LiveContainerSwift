# LiveContainerStudio

A lightweight iOS IPA container with a built-in Swift IDE and multi-target build support.

**Formerly known as LiveContainerSwift.**

[English](#english) · [繁體中文](#繁體中文) · [简体中文](#简体中文) · [日本語](#日本語)

---

## English

LiveContainerStudio (formerly LiveContainerSwift) is a lightweight iOS IPA container that allows users to install, sign, manage, and launch Guest Apps directly on their devices. It also includes a built-in Swift IDE, enabling on-device Swift development, compilation, and IPA packaging without requiring a Mac.

The IDE supports multi-target projects, allowing users to build an application together with its extensions and package them into a single IPA.

### Features

- **IPA Container** — Import, install, manage, and launch Guest Apps directly on iPhone and iPad.
- **Multiple App Instances** — Install separate instances of the same Guest App using custom Bundle IDs.
- **App Signing** — Sign applications using P12 certificates, with signing credentials securely stored in iOS Keychain.
- **Tweak Support** — Dynamically load and manage external tweaks for supported Guest Apps.
- **Built-in Swift IDE** — Create and manage Swift projects directly on your device.
- **On-device Compilation** — Compile and link Swift applications using the integrated Swift toolchain, including Swift Macro support.
- **Multi-Target Build** — Create and build projects with multiple targets, including application and extension targets. Extensions are embedded into the main application and packaged together.
- **Run & Archive** — Build and launch projects as Guest Apps, or package and export them as IPA files.
- **Self-hosting** — LiveContainerStudio can compile itself using its built-in IDE.

### Requirements

- iOS / iPadOS
- For the built-in IDE, the following components must be obtained and imported separately:
  - **Swift Toolchain** — Download the Toolchain ZIP from the GitHub Release Assets and import the extracted directory.
  - **Swift Resource Directory** — Download the ResourceDir ZIP from the GitHub Release Assets and import the extracted directory.
  - **iOS SDK** — Obtain the SDK separately from [xybp888/iOS-SDKs](https://github.com/xybp888/iOS-SDKs), extract it, and import the `iPhoneOS.sdk` directory into the IDE.

See the [Releases](https://github.com/ruri1208/LiveContainerSwift/releases) page for the Toolchain and ResourceDir downloads.

**Note:** The iOS SDK is not included in the application or Release Assets. Users must obtain it separately. The IDE does not require a Mac for on-device development and compilation.

### Limitations

- Only one Guest App session can run at a time.
- Not all applications, extensions, or multiple-instance configurations are supported.
- Tweak compatibility depends on the target application.
- The built-in IDE requires compatible external toolchain components and an iOS SDK.

### Credits

- [LiveContainer](https://github.com/LiveContainer/LiveContainer)
- [Appwright](https://github.com/blackpaw-studio/appwright)

### License

[AGPL-3.0](LICENSE)

---

## 繁體中文

LiveContainerStudio（舊名稱：LiveContainerSwift）是一款輕量級 iOS IPA 容器，可直接在裝置上安裝、簽署、管理及啟動 Guest App。此外，內建 Swift IDE，讓使用者無須 Mac，即可直接在 iPhone 和 iPad 上開發、編譯 Swift 專案並打包成 IPA。

IDE 支援 Multi-Target Build，可在同一個專案中建置主應用程式及其 Extension，並將它們整合打包成同一個 IPA。

### 功能

- **IPA 容器** — 直接在 iPhone 和 iPad 上匯入、安裝、管理及啟動 Guest App。
- **多實例支援** — 使用自訂 Bundle ID，安裝同一個 Guest App 的多個獨立實例。
- **應用程式簽署** — 使用 P12 憑證簽署應用程式，並透過 iOS Keychain 安全儲存簽署憑證。
- **Tweak 支援** — 動態載入及管理相容 Guest App 的外部 Tweak。
- **內建 Swift IDE** — 直接在裝置上建立及管理 Swift 專案。
- **裝置端編譯** — 使用整合的 Swift 工具鏈編譯及連結 Swift 應用程式，並支援 Swift Macro。
- **Multi-Target Build** — 建立及建置包含多個 Target 的專案，支援主應用程式與 Extension Target。Extension 會嵌入主應用程式，並一起打包。
- **Run 與 Archive** — 將專案建置並以 Guest App 啟動，或打包成 IPA 並匯出。
- **Self-hosting** — LiveContainerStudio 可以透過內建 IDE 編譯自己。

### 系統需求

- iOS / iPadOS
- 使用內建 IDE 時，還需要另外取得並匯入以下元件：
  - **Swift Toolchain** — 從 GitHub Release Assets 下載 Toolchain ZIP，解壓縮後將資料夾匯入 IDE。
  - **Swift Resource Directory** — 從 GitHub Release Assets 下載 ResourceDir ZIP，解壓縮後將資料夾匯入 IDE。
  - **iOS SDK** — 從 [xybp888/iOS-SDKs](https://github.com/xybp888/iOS-SDKs) 另外取得 SDK，解壓縮後將 `iPhoneOS.sdk` 資料夾匯入 IDE。

Toolchain 和 ResourceDir 可從 [Releases](https://github.com/ruri1208/LiveContainerSwift/releases) 頁面下載。

**注意：** iOS SDK 不包含在 App 或 Release 附件中，使用者必須自行取得。內建 IDE 無須 Mac，即可直接在裝置上開發及編譯。

### 限制

- 同一時間僅能執行一個 Guest App 工作階段。
- 不保證所有應用程式、Extension 或多實例設定都能正常運作。
- Tweak 相容性取決於目標應用程式。
- 內建 IDE 需要相容的外部工具鏈元件及 iOS SDK。

### 致謝

- [LiveContainer](https://github.com/LiveContainer/LiveContainer)
- [Appwright](https://github.com/blackpaw-studio/appwright)

### 授權

[AGPL-3.0](LICENSE)

---

## 简体中文

LiveContainerStudio（旧名称：LiveContainerSwift）是一款轻量级 iOS IPA 容器，可直接在设备上安装、签名、管理和启动 Guest App。此外，应用内置 Swift IDE，用户无需 Mac，即可直接在 iPhone 和 iPad 上开发、编译 Swift 项目并打包为 IPA。

IDE 支持 Multi-Target Build，可以在同一个项目中构建主应用程序及其 Extension，并将它们整合打包为同一个 IPA。

### 功能

- **IPA 容器** — 直接在 iPhone 和 iPad 上导入、安装、管理和启动 Guest App。
- **多实例支持** — 使用自定义 Bundle ID，安装同一个 Guest App 的多个独立实例。
- **应用签名** — 使用 P12 证书签名应用程序，并通过 iOS Keychain 安全保存签名凭证。
- **Tweak 支持** — 动态加载和管理兼容 Guest App 的外部 Tweak。
- **内置 Swift IDE** — 直接在设备上创建和管理 Swift 项目。
- **设备端编译** — 使用集成的 Swift 工具链编译和链接 Swift 应用程序，并支持 Swift Macro。
- **Multi-Target Build** — 创建和构建包含多个 Target 的项目，支持主应用程序和 Extension Target。Extension 会嵌入主应用程序，并一起打包。
- **Run 与 Archive** — 构建并以 Guest App 启动项目，或将项目打包为 IPA 并导出。
- **Self-hosting** — LiveContainerStudio 可以通过内置 IDE 编译自身。

### 系统要求

- iOS / iPadOS
- 使用内置 IDE 时，还需要另外获取并导入以下组件：
  - **Swift Toolchain** — 从 GitHub Release Assets 下载 Toolchain ZIP，解压后将文件夹导入 IDE。
  - **Swift Resource Directory** — 从 GitHub Release Assets 下载 ResourceDir ZIP，解压后将文件夹导入 IDE。
  - **iOS SDK** — 从 [xybp888/iOS-SDKs](https://github.com/xybp888/iOS-SDKs) 另外获取 SDK，解压后将 `iPhoneOS.sdk` 文件夹导入 IDE。

Toolchain 和 ResourceDir 可从 [Releases](https://github.com/ruri1208/LiveContainerSwift/releases) 页面下载。

**注意：** iOS SDK 不包含在 App 或 Release 附件中，用户必须自行获取。内置 IDE 无需 Mac，即可直接在设备上开发和编译。

### 限制

- 同一时间仅能运行一个 Guest App 会话。
- 不保证所有应用程序、Extension 或多实例配置都能正常运行。
- Tweak 兼容性取决于目标应用程序。
- 内置 IDE 需要兼容的外部工具链组件和 iOS SDK。

### 致谢

- [LiveContainer](https://github.com/LiveContainer/LiveContainer)
- [Appwright](https://github.com/blackpaw-studio/appwright)

### 许可证

[AGPL-3.0](LICENSE)

---

## 日本語

LiveContainerStudio（旧名称：LiveContainerSwift）は、軽量な iOS IPA コンテナです。デバイス上で Guest App のインストール、署名、管理、起動ができます。さらに、Swift IDE を内蔵しており、Mac を使用せずに iPhone および iPad 上で Swift プロジェクトの開発、コンパイル、IPA のパッケージ化が可能です。

IDE は Multi-Target Build に対応しており、メインアプリとその Extension を同じプロジェクト内でビルドし、1 つの IPA にまとめることができます。

### 機能

- **IPA コンテナ** — iPhone および iPad 上で Guest App のインポート、インストール、管理、起動ができます。
- **複数インスタンス** — カスタム Bundle ID を使用して、同じ Guest App の複数の独立したインスタンスをインストールできます。
- **アプリ署名** — P12 証明書でアプリに署名し、署名資格情報を iOS Keychain に安全に保存します。
- **Tweak 対応** — 対応する Guest App 向けに外部 Tweak を動的に読み込み、管理できます。
- **Swift IDE 内蔵** — デバイス上で Swift プロジェクトを作成・管理できます。
- **デバイス上でのコンパイル** — 統合された Swift ツールチェーンで Swift アプリをコンパイルおよびリンクできます。Swift Macro にも対応しています。
- **Multi-Target Build** — 複数の Target を含むプロジェクトを作成・ビルドできます。メインアプリと Extension Target に対応し、Extension はメインアプリに組み込まれて一緒にパッケージ化されます。
- **Run & Archive** — プロジェクトをビルドして Guest App として起動するか、IPA にパッケージ化して書き出せます。
- **Self-hosting** — LiveContainerStudio 自身を内蔵 IDE でコンパイルできます。

### 必要環境

- iOS / iPadOS
- 内蔵 IDE を使用する場合、以下のコンポーネントを別途取得してインポートする必要があります。
  - **Swift Toolchain** — GitHub Release Assets から Toolchain ZIP をダウンロードし、展開したフォルダを IDE にインポートします。
  - **Swift Resource Directory** — GitHub Release Assets から ResourceDir ZIP をダウンロードし、展開したフォルダを IDE にインポートします。
  - **iOS SDK** — [xybp888/iOS-SDKs](https://github.com/xybp888/iOS-SDKs) から SDK を別途取得し、展開した `iPhoneOS.sdk` フォルダを IDE にインポートします。

Toolchain と ResourceDir は [Releases](https://github.com/ruri1208/LiveContainerSwift/releases) ページからダウンロードできます。

**注意：** iOS SDK はアプリ本体および Release Assets には含まれていません。ユーザー自身で取得する必要があります。内蔵 IDE での開発およびコンパイルに Mac は必要ありません。

### 制限事項

- 同時に実行できる Guest App セッションは 1 つです。
- すべてのアプリ、Extension、複数インスタンス構成の動作を保証するものではありません。
- Tweak の互換性は対象アプリに依存します。
- 内蔵 IDE の使用には、互換性のある外部ツールチェーンコンポーネントと iOS SDK が必要です。

### クレジット

- [LiveContainer](https://github.com/LiveContainer/LiveContainer)
- [Appwright](https://github.com/blackpaw-studio/appwright)

### ライセンス

[AGPL-3.0](LICENSE)
