/// 手机版和电视盒子版用同一套代码，打包时用 --dart-define=IPTV_TV=true 打出电视版。
const bool isTvApp = bool.fromEnvironment('IPTV_TV');

/// 两个版本各有自己的安装包，自动更新时下载对应的那个。
const String apkName = isTvApp ? 'iptv-player-tv.apk' : 'iptv-player.apk';
