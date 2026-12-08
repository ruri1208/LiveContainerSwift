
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

## Project Goals

LiveContainerSwift is a lightweight alternative inspired by the original LiveContainer project.

The primary goals are:

- Keep the implementation simple and lightweight.
- Prefer Swift-based implementations.
- Avoid unnecessary dependencies.
- Maintain a clean and understandable project structure.
- Focus on essential container functionality.

## Limitations

This project is still under development.

Current limitations include:

- Multitasking is not supported.
- Only a single guest runtime session is supported.
- Not all iOS applications are guaranteed to work.
- App extensions and certain application-specific capabilities may not be supported.

Compatibility may vary depending on the application and iOS version.

## Requirements

- Xcode
- Swift
- iOS / iPadOS
- A valid signing identity and provisioning profile for the container application

## Building

1. Clone this repository.
2. Open the Xcode project.
3. Configure your Apple Developer Team and signing settings.
4. Build and run on a supported iOS or iPadOS device.

Additional configuration may be required depending on your signing environment.

## Credits

### LiveContainer

This project uses and builds upon ideas and source code from [LiveContainer](https://github.com/LiveContainer/LiveContainer).

Special thanks to the **LiveContainer Team** and all contributors for their original work, research, development, and contributions to the open-source community.

LiveContainer has made this project possible.

**If you find this project useful or interesting, please consider visiting the original LiveContainer repository and showing your appreciation to the LiveContainer Team.**

Original project:

https://github.com/LiveContainer/LiveContainer

All applicable original copyright notices and license terms are retained.

## License

This project is licensed under the **GNU Affero General Public License v3.0 (AGPL-3.0)**.

See [LICENSE](LICENSE) for the full license text.

Modifications and derivative works are distributed under the applicable terms of the AGPL-3.0.

## Disclaimer

LiveContainerSwift is an independent community project.

It is not affiliated with, endorsed by, or officially associated with the LiveContainer Team.

Use this software at your own risk. No warranty is provided.
