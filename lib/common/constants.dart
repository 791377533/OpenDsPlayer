/// 全局常量。版本号唯一维护点是 pubspec.yaml 的 version 字段：
/// pubspec → 打包清单（gradle 注入）→ PackageInfo → main() 启动回填本值。
/// 下面的字面量仅作 PackageInfo 读取失败时的兜底，改版本号勿只改这里。
abstract final class Constants {
  static const appName = 'DsPlayer Open';
  static String appVersion = '1.0.1';

  /// 对外发布版本号（点分四段 1.0.2.NNN 或日期戳 1.0.2-YYYYMMDDHHMM，
  /// pubspec 的 semver 两者都不接受）。
  /// 应用内更新比对与本页展示统一取这里，发版时与 android/version-name.txt
  /// 同步递增；pubspec 只保留 x.y.z+build 供打包器使用。
  static const String releaseVersion = '1.0.2-202612091738';
}
