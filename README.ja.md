# keymaster

生体認証で保護されたKeychain項目にアクセスするためのCLIです。SecItem APIを利用してData Protection keychainにアクセスするので、パスワード入力でなくTouch IDで認証できます。

<img src="touch_id.png" alt="Touch ID" style="zoom:50%;" />

## 先行事例との比較

- [security command-line tool](https://developer.apple.com/documentation/technotes/tn3137-on-mac-keychains#User-interface): 主としてFile-based keychainに焦点を当てたCLIです。
- [johnthethird/keymaster](https://github.com/johnthethird/keymaster): 生体認証した後、File-based keychainにアクセスするCLIです。

これらのCLIでKeychain項目にアクセスするには、パスワードを入力するか「常に許可 (allways allow) 」を設定しなければなりません。



## インストール

macOS 26以降用のUnversal 2 (x86_64 / arm64) を配布しています。 アプリを適当な場所にコピーした後、実行ファイルにPATHを通してください。

```sh
cp -a keymaster.app ~/Applications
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

生体認証を求められます。認証されると標準出力に秘密情報が出力されます。

### 使用例

```sh
keymaster get ubuntu ubuntu-secret | ssh -T ubuntu 'gnome-keyring-daemon --unlock'
```

Keychainから取得した秘密情報をUbuntuサーバーに送信してGNOME Keyringをロック解除します。



## ビルド

```sh
xcodebuild DEVELOPMENT_TEAM=your-team-id
```

