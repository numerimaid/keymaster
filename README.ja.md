# keymaster

keymasterは、秘密情報をmacOSのキーチェーンに保存し、Touch IDによる生体認証で取り出すためのコマンドラインツールです。keymasterは自身のアクセスグループに秘密情報を保存します。他のアプリケーションが保存したキーチェーン項目にはアクセスできません。

面倒くさくて古臭いパスワード入力プロンプトにさよならして、プロっぽくスマートにTouch IDで認証しましょう！

<img src="touch_id.png" alt="Touch ID" width="50%" />

## 先行事例

- [security command-line tool](https://developer.apple.com/documentation/technotes/tn3137-on-mac-keychains#User-interface): Appleが提供するCLIです。キーチェーン関連の機能は主にFile-based Keychainを対象としています。
- [johnthethird/keymaster](https://github.com/johnthethird/keymaster): Touch IDによる認証後にFile-based KeychainにアクセスするCLIです。

File-based Keychainでは、アクセス制御リストの設定によってはパスワードの入力や「常に許可」 (Always Allow)の選択を求められます。

このプロジェクトではData Protection Keychainを使用し、キーチェーン項目自体に生体認証を要求するアクセス制御を設定します。

## インストール

macOS 26以降で動作するUniversal 2 (arm64, x86_64)を[Releases](https://github.com/numerimaid/keymaster/releases)で配布しています。ZIPファイル内の`keymaster.app`を適当な場所にコピーしてください。

```sh
mkdir -p ~/Applications
cp -a keymaster.app ~/Applications
~/Applications/keymaster.app/Contents/MacOS/keymaster help
```

パスが通っているディレクトリにシンボリックリンクを張ると使いやすくなります。例えば、`$HOME/.local/bin`が`$PATH`に含まれているなら:

```sh
mkdir -p ~/.local/bin
ln -s ~/Applications/keymaster.app/Contents/MacOS/keymaster ~/.local/bin/keymaster
```

## 使い方

### 項目の作成

```sh
keymaster add your-account your-service
```

秘密情報の入力を求められます。秘密情報の最大長は1024バイトです。

### 項目の削除

```
keymaster del your-account your-service
```

### 項目の取得

```sh
keymaster get your-account your-service
```

生体認証を求められます。認証に成功すると標準出力に秘密情報が出力されます。出力は改行を含みません。

### ヘルプの表示

```sh
keymaster help
```

```
usage:
  keymaster add|del|get <account> <service>
  keymaster help|version
```

### バージョンの表示

```sh
keymaster version
```

### 使用例

```sh
keymaster get ubuntu ubuntu-secret | ssh -T ubuntu 'gnome-keyring-daemon --unlock'
```

キーチェーンから取得した秘密情報をSSH経由でUbuntuサーバー上の`gnome-keyring-daemon --unlock`に渡す例です。

## 注意事項

- **Touch ID に登録した指紋を追加・削除すると、保存済みの秘密情報を取得できなくなります。重要な秘密情報は別途バックアップしてください。**
- `keymaster.app`から実行ファイルだけを取り出さないでください。
- `keymaster.app` から実行ファイルだけを取り出さないでください。Data Protection Keychainへのアクセスには、アプリケーションバンドルに含まれるProvisioning Profileが必要です。実行ファイルへのシンボリックリンクは使用できます。

## ビルド

```sh
xcodebuild \
  -allowProvisioningUpdates \
  DEVELOPMENT_TEAM=YOUR_TEAM_ID \
  PRODUCT_BUNDLE_IDENTIFIER=com.example.keymaster \
  MARKETING_VERSION=1.0.0 \
  CURRENT_PROJECT_VERSION=1
```

XcodeにApple Developer Accountを設定し、自分のTeam IDと一意なBundle Identifierを指定してください。このプログラムはData Protection Keychainを使用するため、適切なコード署名とProvisioning Profileが必要です。

自分でビルドしたものと配布版でキーチェーンアクセスグループが異なる場合、保存済みの秘密情報が共有できないので注意してください。

```
build/Release/keymaster.app/Contents/MacOS/keymaster
```

開発環境ではビルドしたプログラムを直接実行できます。

## ライセンス

Copyright (C) 2026 numerimaid.com

This software is licensed under the GNU General Public License version 3 or later (GPL-3.0-or-later). See [COPYING](COPYING) for details.