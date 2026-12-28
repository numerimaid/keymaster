# keymaster

生体認証で保護されたKeychain項目にアクセスするためのmacOS用CLIです。SecItem APIを利用してData Protection keychainにアクセスするので、面倒くさくて古臭いパスワード入力プロンプトにさよならできます。プロっぽくスマートにTouch IDで認証しましょう！

<img src="touch_id.png" alt="Touch ID" width="50%" />

## 先行事例

- [security command-line tool](https://developer.apple.com/documentation/technotes/tn3137-on-mac-keychains#User-interface): Appleが提供するCLIです。主にFile-based keychainに焦点を当てており、生体認証はできません。
- [johnthethird/keymaster](https://github.com/johnthethird/keymaster): Touch IDで認証した後、File-based keychainにアクセスするCLIです。

Keychain項目にアクセスするには、どちらのCLIもパスワードを入力するか「常に許可 (allways allow) 」を設定しなければなりません。

## インストール

macOS 26以降で動作するUnversal 2 (arm64, x86_64)を[Releases](https://github.com/numerimaid/keymaster/releases)で配布しています。ZIPファイル内の`keymaster.app`を適当な場所にコピーしてください。

```sh
cp -a keymaster.app ~/Applications
~/Applications/keymaster.app/Contents/MacOS/keymaster help
```

パスが通っているディレクトリにシンボリックリンクを張ると使いやすくなります。例えば、`$HOME/.local/bin`が`$PATH`に含まれているなら:

```sh
ln -f -s ~/Applications/keymaster.app/Contents/MacOS/keymaster ~/.local/bin/keymaster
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

Keychainから取得した秘密情報をUbuntuサーバーに送信してGNOME Keyringのロックを解除します。

## 注意事項

- Touch IDの登録を変更するとKeychain項目が無効になります。
- `keymaster.app`から実行ファイルだけを取り出さにでください。
    - コード署名や公証の関係で起動しません。


## ビルド

```sh
xcodebuild DEVELOPMENT_TEAM=your-team-id MARKETING_VERSION=1.0.0 CURRENT_PROJECT_VERSION=1
```

SecItem APIを利用するためにコード署名が必要です。Apple DeveloperのTeam IDを指定してください。

```
build/Release/keymaster.app/Contents/MacOS/keymaster
```

開発環境ではビルドしたプログラムを直接実行できます。

## ライセンス

このプロジェクトはGNU General Public License v3.0 (GPL-3.0)の下でライセンスされています。詳細は[COPYING](COPYING)を参照してください。