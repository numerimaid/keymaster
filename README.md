(This file was automatically translated from [README.ja.md](README.ja.md))

# keymaster

keymaster is a command-line tool for storing secret information in the macOS Keychain and retrieving it via biometric authentication with Touch ID. keymaster stores secret information within its own access group. It cannot access Keychain items stored by other applications.

Say goodbye to tedious, outdated password entry prompts and authenticate with Touch ID—professional and sleek!

<img src="touch_id.png" alt="Touch ID" width="50%" />

## Prior Art

- [security command-line tool](https://developer.apple.com/documentation/technotes/tn3137-on-mac-keychains#User-interface): A CLI provided by Apple. Keychain-related functionality primarily targets the File-based Keychain.
- [johnthethird/keymaster](https://github.com/johnthethird/keymaster): A CLI that accesses the File-based Keychain after authenticating with Touch ID.

In the File-based Keychain, depending on the access control list settings, you may be prompted to enter a password or select "Always Allow."

This project uses the Data Protection Keychain and configures access controls to require biometric authentication for the keychain items themselves.

## Installation

Universal 2 (arm64, x86_64) for macOS 26 and later is available in [Releases](https://github.com/numerimaid/keymaster/releases). Copy `keymaster.app` from the ZIP file to a suitable location.

```sh
mkdir -p ~/Applications
cp -a keymaster.app ~/Applications
~/Applications/keymaster.app/Contents/MacOS/keymaster help
```

Creating a symbolic link in a directory in your path makes it easier to use. For example, if `$HOME/.local/bin` is included in `$PATH`:

```sh
mkdir -p ~/.local/bin
ln -s ~/Applications/keymaster.app/Contents/MacOS/keymaster ~/.local/bin/keymaster
```

## Usage

### Creating an Item

```sh
keymaster add your-account your-service
```

You will be prompted to enter the secret information. The maximum length of the secret information is 1024 bytes.

### Deleting an Item

```
keymaster del your-account your-service
```

### Retrieving an Item

```sh
keymaster get your-account your-service
```

You will be prompted for biometric authentication. If authentication is successful, the secret information will be printed to standard output. The output does not include a newline.

### Displaying Help

```sh
keymaster help
```

```
usage:
  keymaster add|del|get <account> <service>
  keymaster help|version
```

### Displaying the Version

```sh
keymaster version
```

### Example Usage

```sh
keymaster get ubuntu ubuntu-secret | ssh -T ubuntu 'gnome-keyring-daemon --unlock'
```

This example demonstrates how to pass secret information retrieved from the keychain to `gnome-keyring-daemon --unlock` on an Ubuntu server via SSH.

## Notes

- **Adding or removing fingerprints registered with Touch ID will make it impossible to retrieve stored secret information. Back up important secret information separately.**
- Do not extract only the executable from `keymaster.app`. Accessing the Data Protection Keychain requires a Provisioning Profile included in the application bundle. Symbolic links to the executable may be used.

## Build

```sh
xcodebuild \
  -allowProvisioningUpdates \
  DEVELOPMENT_TEAM=YOUR_TEAM_ID \
  PRODUCT_BUNDLE_IDENTIFIER=com.example.keymaster \
  MARKETING_VERSION=1.0.0 \
  CURRENT_PROJECT_VERSION=1
```

Set up an Apple Developer Account in Xcode and specify your Team ID and a unique Bundle Identifier. Since this program uses the Data Protection Keychain, proper code signing and a Provisioning Profile are required.

Note that if the keychain access groups differ between your custom build and the distribution version, stored secret information cannot be shared.

```
build/Release/keymaster.app/Contents/MacOS/keymaster
```

In a development environment, you can run the built program directly.

## License

Copyright (C) 2026 numerimaid.com

This software is licensed under the GNU General Public License version 3 or later (GPL-3.0-or-later). See [COPYING](COPYING) for details.
