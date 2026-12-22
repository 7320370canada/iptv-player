# IPTV 播放器

手机 IPTV 播放器，用 Flutter 写。第一版只出安卓版，以后可以直接加 iPhone 版。App 只是播放器，不带任何频道，内容来自用户登录的门户。

支持两种登录：Stalker / Ministra 门户的 MAC 登录，和 Xtream Codes（服务器地址 + 用户名 + 密码）。

## 进度

- [x] 阶段 1：项目骨架、门户登录模块、登录界面、账号信息页
- [x] 阶段 2：频道分类、频道列表、搜索、收藏（代码已写，等打包验证）
- [x] 阶段 3：播放（media_kit）、上下切台、全屏、断线重连
- [ ] 阶段 4：测试，打包安卓 APK

## 下载安卓安装包

最新安装包：https://github.com/7320370canada/iptv-player/releases/latest/download/iptv-player.apk

装过一次以后，App 每次启动会自动检查新版本，有新版就提示下载。

签名钥匙存在仓库 Settings → Secrets and variables → Actions 里，名字是 `ANDROID_KEYSTORE_BASE64`。每次都用这把钥匙签名，新版才能覆盖安装。钥匙不在仓库里，请另外保存好。

## 在电脑上跑起来

1. 安装 Flutter：https://docs.flutter.dev/get-started/install
2. 在仓库目录里生成安卓工程文件（只需第一次）：

   ```
   flutter create --platforms=android --org com.iptvplayer .
   ```

3. 安装依赖并运行测试：

   ```
   flutter pub get
   flutter test
   ```

4. 接上安卓手机或打开安卓模拟器后运行：

   ```
   flutter run
   ```

安卓 9 以上默认不允许 http 明文请求，而很多门户是 http。生成工程后，在 `android/app/src/main/AndroidManifest.xml` 的 `<application>` 上加 `android:usesCleartextTraffic="true"`。以后加 iPhone 版时，需要在 `ios/Runner/Info.plist` 里加 `NSAppTransportSecurity` → `NSAllowsArbitraryLoads` = true。

## 代码结构

- `lib/portal/mac.dart`：生成和整理 MAC（00:1A:79 开头）
- `lib/portal/portal_url.dart`：把用户填的门户地址整理成接口地址
- `lib/portal/stalker_client.dart`：和门户通信：握手、读取账号资料、拉取分类和频道
- `lib/accounts/account_store.dart`：账号和 MAC 存在手机的加密存储里
- `lib/screens/home_screen.dart`：横屏主界面：分组、频道、播放窗口、节目单
- `lib/player/`：播放核心和全屏播放，换播放器只改这里
