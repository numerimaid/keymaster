(This file was automatically translated from [README.ja.md](README.ja.md))

# keymaster

A macOS CLI for accessing biometrically protected Keychain items. By leveraging the SecItem API to access the Data Protection keychain, you can say goodbye to tedious, outdated password prompts. Authenticate with Touch ID for a professional, sleek experience!

<img src="touch_id.png" alt="Touch ID" width="50%" />

## Prior Art

- [security command-line tool](https://developer.apple.com/documentation/technotes/tn3137-on-mac-keychains#User-interface): A CLI provided by Apple. It primarily focuses on file-based keychains and does not support biometrics.
- [johnthethird/keymaster](https://github.com/johnthethird/keymaster): A CLI that accesses file-based keychains after authenticating with Touch ID.

To access Keychain items, both CLIs require you to enter a password or set "always allow".

## Installation

Unversal 2 (arm64, x86_64), which runs on macOS 26 or later, is distributed at [Releases](https://github.com/numerimaid/keymaster/releases). Copy `keymaster.app` from the ZIP file to a suitable location.

```sh
cp -a keymaster.app ~/Applications
~/Applications/keymaster.app/Contents/MacOS/keymaster help
```

Creating a symbolic link in a directory in your path makes it easier to use. For example, if `$HOME/.local/bin` is included in `$PATH`:

```sh
ln -f -s ~/Applications/keymaster.app/Contents/MacOS/keymaster ~/.local/bin/keymaster
```

## Usage

### Creating an Entry

```sh
keymaster add your-account your-service
```

You will be prompted to enter the secret information. The maximum length of the secret information is 1024 bytes.

### Deleting an Entry

```
keymaster del your-account your-service
```

### Retrieving an Entry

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

### Example

```sh
keymaster get ubuntu ubuntu-secret | ssh -T ubuntu 'gnome-keyring-daemon --unlock'
```

This sends the secret information retrieved from the Keychain to an Ubuntu server to unlock GNOME Keyring.

## Notes

- Changing the Touch ID registration will invalidate Keychain entries.
- Do not extract only the executable from `keymaster.app`.
    - It will not launch due to code signing and notarization requirements.

## Build

```sh
xcodebuild DEVELOPMENT_TEAM=your-team-id MARKETING_VERSION=1.0.0 CURRENT_PROJECT_VERSION=1
```

Code signing is required to use the SecItem API. Specify your Apple Developer Team ID.

```
build/Release/keymaster.app/Contents/MacOS/keymaster
```

In a development environment, you can run the built program directly.

## License

This project is licensed under the GNU General Public License v3.0 (GPL-3.0). For details, see [COPYING](COPYING).