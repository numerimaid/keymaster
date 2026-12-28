# keymaster

生体認証で保護されたKeychain項目にアクセスするためのCLIです。SecItem APIを利用してData Protection keychainを操作します。

<img src="touch_id.png" alt="スクリーンショット" style="zoom:50%;" />





## 先行事例

- [security command-line tool](https://developer.apple.com/documentation/technotes/tn3137-on-mac-keychains#User-interface): 主としてFile-based keychainに焦点を当てたCLIです。
- [johnthethird/keymaster](https://github.com/johnthethird/keymaster): 生体認証した後、File-based keychainにアクセスするCLIです。

これらのCLIでKeychain項目にアクセスするには、パスワードを入力するか「常に許可 (allways allow) 」を設定しなければなりません。









## インストール

macOS 26以降用のUnversal 2 (x86_64 / arm64) を配布しています。 



## 使い方

```sh
```

生体認証に対応していないsecurityコマンドの代わりに、コマンドラインやシェルスクリプトから利用します。





## ビルド

```sh
xcodebuild DEVELOPMENT_TEAM=your-team-id
```

