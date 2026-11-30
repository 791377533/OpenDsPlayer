import 'dart:io' show Platform;

import 'package:ds_player/services/binary_plugin/binary_plugin_model.dart'
    show BinaryPluginInfo;
import 'package:ds_player/services/plugin_center.dart';
import 'package:ds_player/utils/json_utils.dart';

/// 插件市场纯模型层（docs/plugin/PLUGIN-MARKET-DESIGN.md §二·四）：
/// 市场来源 / 索引 JSON 解析 / 相对路径解析 / 多市场同 id 归并择优。
/// 不含 IO 与安装逻辑（market_manager.dart），保持可离线单测。

/// 包类型：import = 应用内导入（installFromFile 静默装）；
/// apk = APK 直装（系统安装器）；live = 电视源包（JSON，todo4#19：
/// 安装即写入电视配置，应用类条目）；
/// server = 服务包（zip + 包内 server.json，应用类条目：解压到
/// sdcard/dsplayer/server/node/ 并自动创建服务配置，由 nodejs 运行时启动）；
/// source = 源码包（zip + 可选包内 source.json，应用类条目：缺省解压到
/// sdcard/dsplayer/spider/（顶层目录与本地源引擎扫描目录同名直落位），
/// source.json 声明 target=dsplayer 时按包内路径落 dsplayer 树（可含
/// server/ 等配套目录），2026-09-28）
const String kMarketTypeImport = 'import';
const String kMarketTypeApk = 'apk';
const String kMarketTypeLive = 'live';
const String kMarketTypeServer = 'server';
const String kMarketTypeSource = 'source';

/// 条目类别（2026-09-19 todo4#9）：env = 环境（引擎/运行时，给壳子供能力，
/// 默认）；app = 应用（整合包/电视源包等面向完整使用场景的条目）
const String kMarketCategoryEnv = 'env';
const String kMarketCategoryApp = 'app';

/// 用户添加的市场来源（marketList 持久化形态）
class MarketSource {
  final String id;
  final String url;

  /// 展示名：添加时拉取成功回填索引 name；空 = 未拉取（UI 显示 url 截断）
  final String name;
  final bool enabled;
  final DateTime addedAt;

  const MarketSource({
    required this.id,
    required this.url,
    this.name = '',
    this.enabled = true,
    required this.addedAt,
  });

  bool get isRemote => url.startsWith('http://') || url.startsWith('https://');

  Map<String, dynamic> toJson() => {
        'id': id,
        'url': url,
        'name': name,
        'enabled': enabled,
        'addedAt': addedAt.millisecondsSinceEpoch,
      };

  static MarketSource fromJson(Map<String, dynamic> v) => MarketSource(
        id: v['id']?.toString() ?? '',
        url: v['url']?.toString() ?? '',
        name: v['name']?.toString() ?? '',
        enabled: v['enabled'] != false,
        addedAt: DateTime.fromMillisecondsSinceEpoch(
            int.tryParse(v['addedAt']?.toString() ?? '') ?? 0),
      );

  MarketSource withName(String n) => MarketSource(
      id: id, url: url, name: n, enabled: enabled, addedAt: addedAt);
  MarketSource withEnabled(bool v) => MarketSource(
      id: id, url: url, name: name, enabled: v, addedAt: addedAt);
  MarketSource withUrl(String u) => MarketSource(
      id: id, url: u, name: name, enabled: enabled, addedAt: addedAt);
}

/// 索引条目（§二 schema 的 plugins[]）
class MarketEntry {
  final String id;
  final String name;
  final String author;
  final String desc;
  final String version;
  final String type;

  /// 包地址：绝对 URL/路径，或相对索引文件的相对路径（解析见 resolveUrl）
  final String url;
  final int? size;

  /// 包校验和（md5，32 位 hex；可选）。声明后下载强制校验，不符拒装
  /// （防篡改）。官方仓库全量声明。
  final String? md5;
  final String? changelog;
  final String? minApp;

  /// 图标地址（可选）：绝对 URL 或相对索引文件的路径（icons/xx.png）。
  /// 解析与代理重写见 [MarketOffer.resolvedIconUrl]；空则 UI 回落首字母占位。
  final String? icon;
  final List<String> tags;

  /// APK 条目的应用包名（可选，type=apk 专属）：**第三方插件零壳子改动的
  /// 关键**——不在 PluginDescriptors.all 内置注册表的 apk 条目声明 pkg 后，
  /// probeLocal 兜底走通用包探测（isPackageInstalled）判定已安装。内置
  /// 插件（有 Descriptor）无需声明（走 Descriptor.probe）。
  final String? pkg;

  /// 条目平台语义（PC-PLUGIN-DESIGN §4.3-2，可选）：词表对齐 binary 平台键
  /// （`android` / `win32`，预留 `linux`）；缺省 = 不限平台。索引字段只做
  /// UI 预判与徽标（防「下载完才报不支持」浪费流量），安装时以包内
  /// plugin.json 的 binaries 平台键终判（validatePackage 已有）。
  final List<String> platforms;

  /// 条目支持的 CPU 架构（MARKET-ABI-ADAPT-DESIGN §三）：词表对齐
  /// DeviceAbis / PluginIdentity.supportedAbis（arm64-v8a / armeabi-v7a /
  /// x86_64）。**缺省 = ['arm64-v8a']**——历史存量条目全是 arm64 构建，
  /// 用户拍板「没写就是 64」；显式 `[]` = 不限（纯资源/数据形态，如 agent）。
  /// 判定基准 = 宿主**进程 ABI**（并非设备 abilist——32 位壳在 64 位设备上
  /// 同样加载不了 arm64 so）。索引字段只做 UI 预判，安装时另有包内
  /// plugin.json abis / so 目录提取两层终判。
  final List<String> abis;

  /// 类别（2026-09-19 todo4#9）：'env'=环境（引擎/运行时类，默认）/
  /// 'app'=应用（整合包、电视源包等面向完整能力的条目）。
  /// 旧 manifest 未声明归 env；非法值也归 env。
  final String category;

  /// 下架标记（2026-10-17）：true = 已下架——**条目与包仍保留在仓库**
  /// （不删，已装用户记录/徽标匹配不受影响），仅此标记驱动壳子侧过滤：
  /// 市场列表/统计/更新检查一律排除（[MarketManager.merged] 单点过滤 +
  /// [MarketIndex.visibleCount] 计数同口径）
  final bool delisted;

  /// 下架备注（理由/替代建议；空 = 未注明）。条目被排除后当前不进市场
  /// UI，保留字段供未来「已装条目的下架提示」消费与人工排查
  final String? delistedNote;

  bool get isEnvCategory => category == kMarketCategoryEnv;
  bool get isAppCategory => category == kMarketCategoryApp;

  const MarketEntry({
    required this.id,
    required this.name,
    this.author = '',
    this.desc = '',
    required this.version,
    required this.type,
    required this.url,
    this.size,
    this.md5,
    this.changelog,
    this.minApp,
    this.icon,
    this.tags = const [],
    this.category = kMarketCategoryEnv,
    this.pkg,
    this.platforms = const [],
    this.abis = const ['arm64-v8a'],
    this.delisted = false,
    this.delistedNote,
  });

  bool get isApk => type == kMarketTypeApk;

  /// 电视源包（todo4#19）：包体 JSON {lives:[{name,url,ua,epg}]}，安装动作 =
  /// 写入 liveProfiles + 启用；出处声明写在条目 desc（详情页可见）
  bool get isLive => type == kMarketTypeLive;

  /// 服务包（应用类）：zip 解压到 sdcard server/node + 自动创建服务配置
  bool get isServerApp => type == kMarketTypeServer;

  /// 源码包（应用类）：zip 缺省解压到 sdcard/dsplayer/spider/（source.json
  /// target=dsplayer 时按包内路径落 dsplayer 树），本地源自动扫描入库；
  /// 出处声明写在条目 desc
  bool get isSourceApp => type == kMarketTypeSource;

  /// 宿主版本是否不满足最低要求（§三：minApp 声明且
  /// compareVersions(minApp, appVersion) > 0 → 需升级 App，按钮置灰）。
  /// minApp 未声明恒满足。
  bool minAppBlocked(String appVersion) {
    final min = minApp;
    if (min == null || min.isEmpty) return false;
    return PluginCenter.compareVersions(min, appVersion) > 0;
  }

  /// 条目是否适配当前设备（显示与安装共用的唯一判定，
  /// MARKET-PLATFORM-ADAPT-DESIGN §三）：
  /// - apk 条目：隐含 android 专属（桌面恒 false）——三方 apk 无 platforms
  ///   的兜底语义，官方仓规范后也成立（apk 恒标 ["android"]）
  /// - platforms 缺省：不限平台（恒 true，三方兼容）
  /// - platforms 声明：含当前平台键（android/win32，词表对齐
  ///   BinaryPluginInfo.platformKeyOf）才 true
  bool adaptsToCurrentPlatform() {
    if (isApk) return Platform.isAndroid;
    if (platforms.isEmpty) return true;
    final key = BinaryPluginInfo.platformKeyOf(Platform.operatingSystem);
    if (key == null) return false;
    return platforms.contains(key);
  }

  /// 不适配时的用户可读原因（徽标/置灰提示文案）；适配返回 null。
  /// - 桌面 apk / platforms 含 android → 「仅移动端」
  /// - 其余按声明词表生成：仅 Windows / 仅 Linux / 仅 Windows·Linux 等
  String? platformMismatchLabel() {
    if (adaptsToCurrentPlatform()) return null;
    if (isApk || platforms.contains('android')) return '仅移动端';
    if (platforms.isEmpty) return '仅移动端'; // 不可达兜底
    return '仅 ${platforms.map(marketPlatformLabel).join('·')}';
  }

  /// 条目架构是否与当前宿主不匹配（MARKET-ABI-ADAPT-DESIGN §三）：判定
  /// 基准 = **宿主进程 ABI**——dlopen 的硬前提是 so 架构与进程 ABI 一致，
  /// 不是设备 abilist（32 位壳在 64 位设备上同样加载不了 arm64 so）。
  /// [processAbi] null（桌面/未知架构）恒放行；[abis] 空 = 不限恒放行。
  bool abiBlockedOn(String? processAbi) =>
      processAbi != null && abis.isNotEmpty && !abis.contains(processAbi);

  /// 架构不匹配时的用户可读原因（列表徽标/置灰/toast 共用口径，
  /// 对齐 DeviceAbis.unsupportedReason）；匹配返回 null。
  String? abiMismatchLabel(String? processAbi) => abiBlockedOn(processAbi)
      ? '当前设备架构（$processAbi）不受该插件支持'
          '（需要 ${abis.join('/')}）'
      : null;

  /// 列表元信息行：作者 · vX.Y.Z · 大小
  String get sizeText {
    if (size == null || size! <= 0) return '';
    final mb = size! / 1048576;
    return mb >= 1 ? '${mb.toStringAsFixed(1)} MB' : '${(size! / 1024).round()} KB';
  }

  static MarketEntry? parse(Map<String, dynamic> v) {
    final id = v['id']?.toString() ?? '';
    final name = v['name']?.toString() ?? '';
    final version = v['version']?.toString() ?? '';
    final url = v['url']?.toString() ?? '';
    if (id.isEmpty || name.isEmpty || version.isEmpty || url.isEmpty) {
      return null; // 四要素缺一即弃（坏条目不进列表）
    }
    return MarketEntry(
      id: id,
      name: name,
      author: v['author']?.toString() ?? '',
      desc: v['desc']?.toString() ?? '',
      version: version,
      type: (v['type']?.toString() == kMarketTypeApk
          ? kMarketTypeApk
          : v['type']?.toString() == kMarketTypeLive
              ? kMarketTypeLive
              : v['type']?.toString() == kMarketTypeServer
                  ? kMarketTypeServer
                  : v['type']?.toString() == kMarketTypeSource
                      ? kMarketTypeSource
                      : kMarketTypeImport),
      url: url,
      size: int.tryParse(v['size']?.toString() ?? ''),
      md5: _nonEmpty(v['md5']),
      changelog: _nonEmpty(v['changelog']),
      minApp: _nonEmpty(v['minApp']),
      icon: _nonEmpty(v['icon']),
      tags: [
        if (v['tags'] is List)
          for (final t in v['tags'] as List) t.toString(),
      ],
      category: v['category']?.toString() == kMarketCategoryApp
          ? kMarketCategoryApp
          : kMarketCategoryEnv,
      pkg: _nonEmpty(v['pkg']),
      platforms: [
        if (v['platforms'] is List)
          for (final p in v['platforms'] as List) p.toString(),
      ],
      // abis：显式数组按声明（空数组 = 不限）；**字段缺失/非数组 = 缺省
      // ['arm64-v8a']**（历史存量语义，MARKET-ABI-ADAPT-DESIGN §三）
      abis: v['abis'] is List
          ? [for (final a in v['abis'] as List) a.toString()]
          : const ['arm64-v8a'],
      delisted: v['delisted'] == true,
      delistedNote: _nonEmpty(v['delistedNote']),
    );
  }

  static String? _nonEmpty(dynamic v) {
    final s = v?.toString() ?? '';
    return s.isEmpty ? null : s;
  }
}

/// 市场索引（索引 JSON 解析结果）
class MarketIndex {
  final String name;
  final String desc;
  final String updatedAt;

  /// 市场级图标（顶层 `logo`，§十三 增补）：相对索引路径或绝对 URL，
  /// UI 在市场行头像处消费（解析/代理重写见 MarketManager.sourceLogoUrl）；
  /// 未声明回落首字符占位
  final String logo;
  final List<MarketEntry> plugins;

  /// 上架（未下架）条目数——市场源管理列表「N 个插件」徽标口径
  /// （2026-10-17 下架机制：统计与列表同源排除 delisted）
  int get visibleCount => plugins.where((e) => !e.delisted).length;

  const MarketIndex({
    required this.name,
    this.desc = '',
    this.updatedAt = '',
    this.logo = '',
    this.plugins = const [],
  });

  /// 解析索引 JSON 原文；无 plugins 数组或全坏条目仍返回索引（空列表）
  static MarketIndex? parse(String raw) {
    final v = JsonUtils.parseMap(raw);
    if (v == null) return null;
    final plugins = <MarketEntry>[];
    if (v['plugins'] is List) {
      for (final e in v['plugins'] as List) {
        if (e is Map) {
          final entry = MarketEntry.parse(e.cast<String, dynamic>());
          if (entry != null) plugins.add(entry);
        }
      }
    }
    return MarketIndex(
      name: v['name']?.toString() ?? '',
      desc: v['desc']?.toString() ?? '',
      updatedAt: v['updatedAt']?.toString() ?? '',
      logo: MarketEntry._nonEmpty(v['logo']) ?? '',
      plugins: plugins,
    );
  }
}

/// 归并后的来源行（详情弹层「N 个来源」一条 = 一个市场提供的该插件条目）
class MarketOffer {
  final MarketEntry entry;
  final String sourceId;
  final String sourceName;
  final bool sourceEnabled;

  /// entry.url 按来源 base 解析后的绝对地址
  final String resolvedUrl;

  /// entry.icon 按来源 base 解析 + GitHub 代理重写后的最终地址；
  /// 无图标 = ''（UI 回落首字母占位）
  final String resolvedIconUrl;

  const MarketOffer({
    required this.entry,
    required this.sourceId,
    required this.sourceName,
    required this.sourceEnabled,
    required this.resolvedUrl,
    this.resolvedIconUrl = '',
  });
}

/// 归并条目（§四）：同 id 多市场合并为一项，版本 compareVersions 最高者
/// 为主条目；版本相同按市场添加顺序取先。offers 按版本降序。
class MergedMarketEntry {
  final String id;
  final String name;
  final MarketOffer best;
  final List<MarketOffer> offers;

  const MergedMarketEntry({
    required this.id,
    required this.name,
    required this.best,
    required this.offers,
  });

  /// 最高市场版本（best.entry.version）
  String get version => best.entry.version;

  /// 图标最终地址（best 来源解析，含代理重写；'' = 无图标用首字母占位）
  String get iconUrl => best.resolvedIconUrl;

  /// 全来源中是否存在高于 [localVersion] 的版本
  bool hasUpdate(String localVersion) {
    if (localVersion.isEmpty) return false;
    return offers
        .any((o) => PluginCenter.compareVersions(o.entry.version, localVersion) > 0);
  }

  /// 归并一组（来源顺序 = 市场添加顺序）；[offers] 的顺序即择优权重
  static List<MergedMarketEntry> merge(List<MarketOffer> offers) {
    final byId = <String, List<MarketOffer>>{};
    for (final o in offers) {
      byId.putIfAbsent(o.entry.id, () => []).add(o);
    }
    final result = <MergedMarketEntry>[];
    for (final e in byId.entries) {
      final sorted = [...e.value]..sort(_byVersionDesc);
      final best = sorted.first;
      result.add(MergedMarketEntry(
        id: e.key,
        name: best.entry.name,
        best: best,
        offers: sorted,
      ));
    }
    result.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return result;
  }

  static int _byVersionDesc(MarketOffer a, MarketOffer b) {
    final c = PluginCenter.compareVersions(b.entry.version, a.entry.version);
    if (c != 0) return c;
    return 0; // 同版本保持来源顺序（stable sort 由调用方列表序保证）
  }
}

/// 市场条目 id ↔ 本地插件 name 的宽松匹配键：小写并剔除分隔符（-/_/空白）。
/// 三方市场作者惯用下划线 id 配连字符 name（duoju_lite_green ↔
/// duoju-lite-green 实锤，2026-10-03），归一化后相等即视为同一插件。
String marketIdMatchKey(String s) =>
    s.toLowerCase().replaceAll(RegExp(r'[-_\s]'), '');

/// platforms 词表 → 展示名（对齐 binary 平台键；未知值原样）。
/// model 层单一来源，UI 徽标与 platformMismatchLabel 共用。
String marketPlatformLabel(String key) => switch (key) {
      'android' => 'Android',
      'win32' => 'Windows',
      'linux' => 'Linux',
      _ => key,
    };

/// 市场列表默认可见性（MARKET-PLATFORM-ADAPT-DESIGN §4.1）：「全部架构」
/// 开关关时消费，**平台 + 架构两维**——① `adaptsToCurrentPlatform()`；
/// ② `!abiBlocked`（当前**进程 ABI** 不在插件支持矩阵内，基准 = dlopen
/// 硬前提是 so 架构与进程 ABI 一致、不是设备 abilist；集合由
/// MarketManager.probeLocal 按 DeviceAbis 填充）。已装条目一概豁免，防
/// 「装过的东西不见了」（更新/卸载入口必须可达）；开关打开时调用方不过滤
/// （不适配条目仍置灰禁装）。
bool marketEntryVisible(
  MarketEntry entry, {
  required bool installed,
  required bool abiBlocked,
}) =>
    installed || (entry.adaptsToCurrentPlatform() && !abiBlocked);

/// import（binary 服务）条目 ↔ 本地 binary 实体匹配（MarketManager.probeLocal
/// 兜底消费）。[entities] = 本地扫描结果 (name, version) 列表；[recordName] =
/// 安装记录里的包 name（无记录 null）。匹配返回本地版本，不匹配返回 null
/// （= 未安装）。两级：① id 归一化匹配（id 与 name 仅分隔符/大小写差异时
/// 命中——存量已装零重装恢复识别）；② 记录 name 精确反查（id 与 name
/// 完全无关时兜底，仍要求实体在扫描结果中——本地已删即感知卸载）。
String? matchBinaryEntity({
  required String entryId,
  required String? recordName,
  required List<(String, String)> entities,
}) {
  final key = marketIdMatchKey(entryId);
  if (key.isNotEmpty) {
    for (final (name, version) in entities) {
      if (marketIdMatchKey(name) == key) return version;
    }
  }
  if (recordName != null && recordName.isNotEmpty) {
    for (final (name, version) in entities) {
      if (name == recordName) return version;
    }
  }
  return null;
}

/// 相对路径解析（§2.2）：[url] 非 http(s) 且非绝对路径时，按 [base]
/// （索引 URL 或本地文件路径）所在目录拼接。base 为 null 时原样返回。
String resolveMarketUrl(String url, String? base) {
  if (base == null || base.isEmpty) return url;
  if (url.startsWith('http://') ||
      url.startsWith('https://') ||
      url.startsWith('/')) {
    return url;
  }
  final i = base.lastIndexOf('/');
  if (i < 0) return url;
  return '${base.substring(0, i + 1)}$url';
}
