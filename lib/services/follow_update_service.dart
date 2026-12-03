import 'dart:async';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/history_service.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/services/t4/t4_client.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:get/get.dart';

/// 追更检测缓存：一条收藏对应一条 [FollowInfo]。
///
/// 数据口径：
/// - playable：当前源详情里**所有线路**的最大集号（多线路取数字最大）；
/// - watched：所有播放历史里同一 vodId 的最大集号（episodeIndex + 1）；
/// - hasUpdate：playable > watched（「当前源可播至 > 看到」即算有更新）。
class FollowInfo {
  final int playable;
  final int watched;
  final DateTime checkedAt;
  final String? error;

  const FollowInfo({
    required this.playable,
    required this.watched,
    required this.checkedAt,
    this.error,
  });

  int get newCount =>
      playable > watched ? playable - watched : 0;

  bool get hasUpdate => newCount > 0;

  Map<String, dynamic> toMap() => {
        'playable': playable,
        'watched': watched,
        'checkedAt': checkedAt.millisecondsSinceEpoch,
        if (error != null) 'error': error,
      };

  factory FollowInfo.fromMap(Map map) => FollowInfo(
        playable: (map['playable'] as num?)?.toInt() ?? 0,
        watched: (map['watched'] as num?)?.toInt() ?? 0,
        checkedAt: DateTime.fromMillisecondsSinceEpoch(
          (map['checkedAt'] as num?)?.toInt() ?? 0,
        ),
        error: map['error']?.toString(),
      );
}

/// 收藏页打开时自动跑一轮追更检测；「点击更新」可强制重跑。
/// 结果写回收藏条目（跟随备份/导出），不新增 Hive box。
class FollowUpdateService extends GetxService {
  static FollowUpdateService get to => Get.find();

  final infos = RxMap<String, FollowInfo>();
  final checking = false.obs;

  int _generation = 0;
  DateTime _lastRun = DateTime.fromMillisecondsSinceEpoch(0);

  FollowInfo? info(String key) => infos[key];

  /// [force]=true 用于「点击更新」；自动检测 10 秒内不重复跑，
  /// 避免同一页面内反复重建导致网络风暴。
  Future<void> checkAll({bool force = false}) async {
    if (!force && DateTime.now().difference(_lastRun) < const Duration(seconds: 10)) {
      return;
    }
    final gen = ++_generation;
    checking.value = true;
    _lastRun = DateTime.now();
    try {
      // ignore: invalid_use_of_protected_member
      final entries = FavoriteService.to.favorites.value.entries.toList();
      for (final e in entries) {
        if (infos.containsKey(e.key)) continue;
        final raw = e.value is Map ? (e.value as Map)['followInfo'] : null;
        if (raw is Map) infos[e.key] = FollowInfo.fromMap(raw);
      }
      // 三路并发：慢源不拖垮整轮；单条 15 秒硬上限。
      for (var start = 0; start < entries.length; start += 3) {
        if (gen != _generation) return;
        final batch = entries.skip(start).take(3).toList();
        await Future.wait([
          for (final e in batch)
            _checkOne(e.key, e.value is Map ? Map<String, dynamic>.from(e.value as Map) : <String, dynamic>{}),
        ]);
      }
    } finally {
      if (gen == _generation) checking.value = false;
    }
  }

  Future<void> _checkOne(String key, Map<String, dynamic> entry) async {
    final vodId = entry['vodId']?.toString() ?? '';
    String? error;
    String? detailVodId;
    var playable = 0;
    try {
      if (vodId.isEmpty) throw const FormatException('缺少影片 id');
      final tuple = SiteTuple.fromMap((entry['site'] as Map?) ?? const <String, dynamic>{});
      var site = SiteController.to.byKey(tuple.key);
      site ??= T4Site(
        key: tuple.key,
        name: tuple.key,
        api: tuple.api,
        ext: tuple.ext,
        sourceType: tuple.sourceType,
      );
      final vod = await T4Client(site)
          .detail(vodId)
          .timeout(const Duration(seconds: 15));
      if (vod == null) throw const FormatException('源未返回详情');
      detailVodId = vod.vodId.isEmpty ? null : vod.vodId;
      playable = maxPlayable(vod);
      // 详情拿不到数字集号时，退回源备注里的「更新至 N 集」。
      if (playable <= 0) playable = episodeFromRemarks(vod.vodRemarks);
    } catch (e) {
      error = e.toString();
    }
    final watched = watchedEpisodeFor(
      key,
      entry,
      detailVodId: detailVodId,
    );
    final previous = infos[key];
    final info = FollowInfo(
      playable: playable > 0 ? playable : (previous?.playable ?? 0),
      watched: watched,
      checkedAt: DateTime.now(),
      error: error,
    );
    infos[key] = info;
    // 持久化到收藏条目本身：下次进入页面未检测完成也能显示上次结果。
    entry['followInfo'] = info.toMap();
    try {
      GStorage.favorite.put(key, entry);
      // ignore: invalid_use_of_protected_member
      FavoriteService.to.favorites[key] = entry;
    } catch (_) {}
  }

  /// 多线路取最大：逐线路解析集号，取所有线路中的最大值。
  static int maxPlayable(T4Vod vod) {
    var max = 0;
    for (final line in vod.lines) {
      var index = 0;
      for (final episode in line.episodes) {
        index++;
        final match = RegExp(r'\d+').firstMatch(episode.name);
        final number = match == null
            ? index
            : (int.tryParse(match.group(0) ?? '') ?? index);
        if (number > max) max = number;
      }
    }
    return max;
  }

  static int episodeFromRemarks(String remarks) {
    final match = RegExp(r'(?:更新至|全|共)\s*(\d+)\s*[集话期]').firstMatch(remarks);
    return match == null ? 0 : (int.tryParse(match.group(1) ?? '') ?? 0);
  }

  /// 多条线路/多个源的观看历史取最大集号，和「看到第几集」口径一致。
  int watchedEpisode(String vodId) {
    if (vodId.isEmpty) return 0;
    var max = 0;
    // ignore: invalid_use_of_protected_member
    for (final e in HistoryService.to.histories.value.entries) {
      final item = e.value;
      if (item is! Map) continue;
      if (item['vodId']?.toString() != vodId) continue;
      final index = (item['episodeIndex'] as num?)?.toInt() ?? 0;
      if (index + 1 > max) max = index + 1;
    }
    return max;
  }

  /// 收藏条目的 vodId 是列表 id，而播放历史写的是详情回显 vodId——
  /// 部分源两者不一致（history_service.dart 的 merge 注释有实锤），
  /// 只按 vodId 匹配会恒为 0。这里按「收藏 key / 详情 id / 片名」多口径回查。
  int watchedEpisodeFor(
    String favoriteKey,
    Map<String, dynamic> entry, {
    String? detailVodId,
  }) {
    final favVodId = entry['vodId']?.toString() ?? '';
    final ids = <String>{favVodId};
    if (detailVodId != null && detailVodId.isNotEmpty) ids.add(detailVodId);
    ids.remove('');
    final tuple = SiteTuple.fromMap(
      (entry['site'] as Map?) ?? const <String, dynamic>{},
    );
    final name = entry['vodName']?.toString() ?? '';
    var max = 0;

    void consider(dynamic item) {
      if (item is! Map) return;
      final index = (item['episodeIndex'] as num?)?.toInt() ?? 0;
      if (index + 1 > max) max = index + 1;
    }

    // ignore: invalid_use_of_protected_member
    final histories = HistoryService.to.histories.value;
    // 1) 精确 key：收藏 key = siteKey:列表id；详情 id 另算一个 key
    consider(histories[favoriteKey]);
    for (final id in ids) {
      final hk = tuple.key.isNotEmpty
          ? HistoryService.keyOf(tuple.key, id)
          : favoriteKey;
      consider(histories[hk]);
    }
    // 2) 兜底扫描：同站 +（id 命中候选 或 片名一致）
    for (final e in histories.entries) {
      final item = e.value;
      if (item is! Map) continue;
      final hSite = ((item['site'] as Map?)?['key']?.toString() ?? '');
      if (tuple.key.isNotEmpty && hSite.isNotEmpty && hSite != tuple.key) {
        continue;
      }
      final id = item['vodId']?.toString() ?? '';
      final hName = item['vodName']?.toString() ?? '';
      if (ids.contains(id) || (name.isNotEmpty && hName == name)) {
        consider(item);
      }
    }
    return max;
  }
}
