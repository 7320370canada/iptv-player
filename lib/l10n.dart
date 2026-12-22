import 'dart:ui';

/// 手机系统语言是中文时显示中文，其他语言都显示英文。
final bool isChinese = PlatformDispatcher.instance.locale.languageCode == 'zh';

/// 按系统语言选中文或英文。
String tr(String zh, String en) => isChinese ? zh : en;
