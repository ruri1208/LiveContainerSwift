
# LiveContainerSwift

A lightweight, Swift-based iOS app container inspired by LiveContainer.

LiveContainerSwift allows users to import, manage, sign, and load guest iOS applications inside a container app without installing each guest app as a standalone application.

Built with Swift and SwiftUI, with a focus on simplicity, lightweight architecture, and native iOS integration.

## Features

- **IPA Import** — Import and manage IPA files directly.
- **Guest App Management** — Install, delete, reset, and export guest applications.
- **On-Device Signing** — Sign guest applications using an imported P12 signing identity.
- **Keychain Storage** — Securely store signing credentials.
- **Provisioning Profile Support** — Use the container application's embedded provisioning profile.
- **Guest Runtime** — Load and execute guest application code inside the container.
- **Direct Loading** — Support direct guest executable loading.
- **iPhone & iPad Support** — Designed for both iOS and iPadOS.
- **SwiftUI Interface** — Native interface built with SwiftUI.

## Screenshots

https://github.com/user-attachments/assets/5d2aa7de-638a-48e3-84af-2deafc36b757

https://github.com/user-attachments/assets/52d675db-a4fa-49f8-a3ed-bcef28ce0853

## Project Goals

LiveContainerSwift is a lightweight alternative inspired by the original LiveContainer project.

The main goals are:

- Keep the project simple and lightweight.
- Prefer native Swift implementations.
- Avoid unnecessary dependencies.
- Maintain a clean and understandable project structure.
- Focus on essential app container functionality.

## Limitations

LiveContainerSwift is still under development.

Current limitations include:

- Multitasking is not supported.
- Only one guest application session can run at a time.
- Not all iOS applications are guaranteed to work.
- App extensions and certain application-specific capabilities may not be supported.
- Compatibility may vary depending on the guest application and iOS version.

## Requirements

- Xcode
- Swift
- iOS / iPadOS
- A valid signing identity and provisioning profile for the container application
- Apple's Swift ASN.1 package (`swift-asn1`)

## Required Dependency

**Important: LiveContainerSwift requires Apple's `swift-asn1` package to compile.**

You must manually add this dependency in Xcode before building the project.

If the `SwiftASN1` package product is missing, the project will fail to compile.

Package repository:

https://github.com/apple/swift-asn1

### Adding SwiftASN1 in Xcode

1. Download the LiveContainerSwift source code from this repository.
2. Extract the downloaded source code.
3. Open the `.swiftpm` project in Xcode.
4. In Xcode, select **File → Add Package Dependencies**.
5. Enter the following package URL:

   `https://github.com/apple/swift-asn1.git`

6. Select a suitable package version.
7. Add the **SwiftASN1** product to the application target.
8. Wait for Xcode to resolve the package dependency.

After completing these steps, the project should be ready to build.

For more information, see Apple's official documentation:

https://developer.apple.com/documentation/xcode/adding-package-dependencies-to-your-app

## Building

1. Download or clone this repository.
2. Open the `.swiftpm` project directly in Xcode.
3. Add the required `swift-asn1` package dependency.
4. Select the **SwiftASN1** product for the application target.
5. Configure your Apple Developer Team and code signing settings.
6. Ensure the container application has a valid signing identity and provisioning profile.
7. Select a supported iPhone or iPad device.
8. Build and run the project.

Additional configuration may be required depending on your signing environment.

## Credits

#### LiveContainer

This project is inspired by and builds upon ideas and source code from the original LiveContainer project.

Special thanks to the **LiveContainer Team** and all contributors for their original work, research, development, and contributions to the open-source community.

LiveContainer has made this project possible.

If you find this project useful or interesting, please consider visiting the original repository and showing your appreciation to the LiveContainer Team.

Original project:

https://github.com/LiveContainer/LiveContainer

All applicable original copyright notices and license terms are retained.

## Third-Party Dependencies

- [swift-asn1](https://github.com/apple/swift-asn1) — Apple's Swift implementation of ASN.1. Licensed under Apache-2.0.

Special thanks to Apple and the Swift community for maintaining this package.

## License

This project is licensed under the **GNU Affero General Public License v3.0 (AGPL-3.0)**.

See the [LICENSE](LICENSE) file for the full license text.

Modifications and derivative works must comply with the applicable license terms.

## Disclaimer

LiveContainerSwift is an independent community project.

It is not affiliated with, endorsed by, or officially associated with the LiveContainer Team.

This project is provided as-is, without any warranty. Use it at your own risk.




