import 'dart:convert'
    show base64Decode, base64Encode, jsonDecode, jsonEncode, utf8;
import 'dart:io' show Directory, File;

import 'package:dio/dio.dart';
import 'package:ds_player/services/history_service.dart';
import 'package:ds_player/services/py_plugin/py_binary_source.dart';
import 'package:ds_player/services/py_plugin/py_source_store.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/utils/platform_utils.dart';
import 'package:ds_player/utils/recursive_list.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:get/get.dart';

/// 一次 WebDAV 同步的结果摘要（用于 toast / 日志）
class WebDavSyncResult {
  const WebDavSyncResult({
    required this.pulled,
    required this.dropped,
    required this.pushed,
    required this.total,
    required this.remoteCreated,
    required this.historyPulled,
    required this.historyTotal,
  });

  /// 从远端合并进本地的新收藏条目数
  final int pulled;

  /// 本地被移除的收藏条目数（远端删除传播过来）
  final int dropped;

  /// 本地合并上传给远端的新收藏条目数
  final int pushed;

  /// 合并后收藏总数
  final int total;

  /// 远端文件原本不存在（首次创建）
  final bool remoteCreated;

  /// 本次从远端合并进本地的观看记录条数（看到哪一集 / 片头片尾记忆）
  final int historyPulled;

  /// 合并后观看记录总条数
  final int historyTotal;

  String get summary {
    final parts = <String>[];
    if (pulled > 0) parts.add('拉取收藏 $pulled 条');
    if (dropped > 0) parts.add('移除收藏 $dropped 条');
    if (pushed > 0) parts.add('上传收藏 $pushed 条');
    if (parts.isEmpty) parts.add('收藏无变化');
    parts.add('观看记录 $historyTotal 条');
    if (historyPulled > 0) parts.add('同步进度/片头 $historyPulled 条');
    if (remoteCreated) parts.add('已创建远端文件');
    return '同步完成：${parts.join('，')}';
  }
}

/// WebDAV 收藏 + 观看记录同步（手机 / 电脑共用同一份远端快照）。
///
/// 远端文件是 JSON 快照：
/// `{"version":2,"updatedAt":...,"favorites":{...},"histories":{...}}`。
/// `favorites` 与 `FavoriteService.exportJson()` 兼容，`histories` 与
/// `HistoryService.exportJson()` 兼容——「看到哪一集」和「片头/片尾记忆」
/// 都存在播放历史里，只同步收藏是不完整的。
///
/// 同步采用「三路合并」：base = 上次同步成功后的快照、local = 本机数据、
/// remote = 远端快照。新增、修改（按条目 time 取新）与删除都能在两端传播；
/// 首次同步（无 base）按并集处理。v1 旧快照没有 histories 段时，历史部分
/// 一律按「首次/并集」处理，防止旧文件把本机已有观看记录误判为删除。
class WebDavSyncService extends GetxService {
  static WebDavSyncService get to => Get.find();

  /// 默认远端相对路径（两端填同一个即可互通）
  static const String defaultPath = 'dsplayer/favorites.json';

  final syncing = false.obs;

  bool get configured =>
      Pref.webdavUrl.trim().isNotEmpty && Pref.webdavUser.trim().isNotEmpty;

  String get remotePath =>
      Pref.webdavPath.trim().isEmpty ? defaultPath : Pref.webdavPath.trim();

  DateTime? get lastSyncAt {
    final t = Pref.webdavLastSyncAt;
    return t > 0 ? DateTime.fromMillisecondsSinceEpoch(t) : null;
  }

  /// 清除配置与同步水位（下次同步重新按「首次」并集处理）
  void clearConfig() {
    Pref.webdavUrl = '';
    Pref.webdavUser = '';
    Pref.webdavPassword = '';
    Pref.webdavPath = '';
    Pref.webdavAutoSync = false;
    Pref.webdavBaseSnapshot = '';
    Pref.webdavLastSyncAt = 0;
    // py 源同步共用服务器配置，清配置时一并清其独立水位与路径
    Pref.webdavPyPath = '';
    Pref.webdavPyAutoSync = false;
    Pref.webdavPyBaseSnapshot = '';
    Pref.webdavPyLastSyncAt = 0;
  }

  /// 执行一次双向同步。未配置 / 正在同步 / 网络或格式错误时抛异常，
  /// 由页面层转成 toast。
  Future<WebDavSyncResult> sync() async {
    if (!configured) throw const FormatException('尚未配置 WebDAV');
    if (syncing.value) throw StateError('同步正在进行');
    syncing.value = true;
    try {
      return await _syncInternal();
    } on DioException catch (e) {
      throw FormatException('网络连接失败：${e.message ?? e.type.name}');
    } finally {
      syncing.value = false;
    }
  }

  Future<WebDavSyncResult> _syncInternal() async {
    final baseUrl = Pref.webdavUrl.trim();
    final user = Pref.webdavUser.trim();
    final pass = Pref.webdavPassword;
    final path = remotePath;
    final auth = 'Basic ${base64Encode(utf8.encode('$user:$pass'))}';
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 20),
        sendTimeout: const Duration(seconds: 30),
        // 4xx 交给业务判断（404=远端不存在、409=目录缺失、401=认证错）
        validateStatus: (s) => s != null && s < 500,
        headers: {'Authorization': auth},
      ),
    );
    final url = _resolve(baseUrl, path).toString();

    // 1) 拉远端快照（兼容 v1：只有 favorites 的旧文件）
    final remoteFav = <String, Map<String, dynamic>>{};
    final remoteHist = <String, Map<String, dynamic>>{};
    var remoteHasHistories = false;
    var remoteExists = false;
    final getResp = await dio.get<String>(
      url,
      options: Options(
        responseType: ResponseType.plain,
        headers: {'Authorization': auth},
      ),
    );
    final getCode = getResp.statusCode ?? 0;
    if (getCode == 200) {
      remoteExists = true;
      final body = getResp.data?.toString().trim() ?? '';
      if (body.isNotEmpty) {
        final decoded = jsonDecode(body);
        if (decoded is! Map || decoded['favorites'] is! Map) {
          throw const FormatException('远端文件不是收藏快照（缺少 favorites）');
        }
        remoteFav.addAll(_normalize(decoded['favorites']));
        if (decoded['histories'] is Map) {
          remoteHasHistories = true;
          remoteHist.addAll(_normalize(decoded['histories']));
        }
      }
    } else if (getCode == 404 || getCode == 409) {
      remoteExists = false;
    } else if (getCode == 401 || getCode == 403) {
      throw FormatException('WebDAV 账号或密码错误（HTTP $getCode）');
    } else {
      throw FormatException('读取远端失败（HTTP $getCode）');
    }

    // 2) 本机数据 + 上次同步水位（base）
    // ignore: invalid_use_of_protected_member
    final localFav = _normalize(FavoriteService.to.favorites.value);
    // ignore: invalid_use_of_protected_member
    final localHist = _normalize(HistoryService.to.histories.value);

    Map<String, Map<String, dynamic>>? baseFav;
    Map<String, Map<String, dynamic>>? baseHist;
    var baseHasHistories = false;
    final saved = Pref.webdavBaseSnapshot;
    if (saved.isNotEmpty) {
      try {
        final decoded = jsonDecode(saved);
        if (decoded is Map && decoded['favorites'] is Map) {
          baseFav = _normalize(decoded['favorites']);
          if (decoded['histories'] is Map) {
            baseHasHistories = true;
            baseHist = _normalize(decoded['histories']);
          }
        }
      } catch (_) {
        // 水位损坏按「首次同步」处理（并集，不删任何一端）
      }
    }

    // 任一端是旧版快照（缺 histories 段）→ 历史按并集合并，绝不误删
    final histBase = (remoteHasHistories && baseHasHistories) ? baseHist : null;

    final mergedFav = _merge(baseFav, localFav, remoteFav);
    final mergedHistRaw = _merge(
      histBase,
      localHist,
      remoteHist,
      combine: _mergeHistoryEntry,
    );

    final pulled = mergedFav.keys.where((k) => !localFav.containsKey(k)).length;
    final dropped = localFav.keys
        .where((k) => !mergedFav.containsKey(k))
        .length;
    final pushed = mergedFav.keys
        .where((k) => !remoteFav.containsKey(k))
        .length;
    final historyPulled = mergedHistRaw.keys
        .where((k) => !localHist.containsKey(k))
        .length;

    // 3) 写回本地（整份覆盖，含删除传播）。历史按 500 条上限裁剪，
    //    返回值即最终快照，远端与水位都用它，避免两端条数反复抖动
    await FavoriteService.to.replaceAll(mergedFav);
    final mergedHist = await HistoryService.to.replaceAll(mergedHistRaw);

    // 4) 推回远端；409/404 说明父目录不存在，逐级 MKCOL 后重试一次
    final payload = jsonEncode({
      'version': 2,
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
      'favorites': mergedFav,
      'histories': mergedHist,
    });
    Future<int> putOnce() async {
      final r = await dio.put<String>(
        url,
        data: payload,
        options: Options(
          responseType: ResponseType.plain,
          headers: {
            'Authorization': auth,
            'Content-Type': 'application/json; charset=utf-8',
          },
        ),
      );
      return r.statusCode ?? 0;
    }

    var putCode = await putOnce();
    if (putCode == 409 || putCode == 404) {
      for (final dir in _parentDirs(baseUrl, path)) {
        try {
          await dio.request(
            dir.toString(),
            options: Options(
              method: 'MKCOL',
              headers: {'Authorization': auth},
            ),
          );
        } catch (_) {
          // 405（已存在）/ 403（无建目录权限但目录已存在）都忽略，
          // 最终以重试 PUT 的状态码为准
        }
      }
      putCode = await putOnce();
    }
    if (putCode == 401 || putCode == 403) {
      throw FormatException('WebDAV 账号或密码错误（HTTP $putCode）');
    }
    if (putCode < 200 || putCode >= 300) {
      throw FormatException('上传远端失败（HTTP $putCode）');
    }

    // 5) 记录本次同步水位（供下次三路合并识别删除）
    Pref.webdavBaseSnapshot = jsonEncode({
      'favorites': mergedFav,
      'histories': mergedHist,
    });
    Pref.webdavLastSyncAt = DateTime.now().millisecondsSinceEpoch;

    return WebDavSyncResult(
      pulled: pulled,
      dropped: dropped,
      pushed: pushed,
      total: mergedFav.length,
      remoteCreated: !remoteExists,
      historyPulled: historyPulled,
      historyTotal: mergedHist.length,
    );
  }
}

/// 把服务器根地址与相对路径拼成文件 URL；各段交给 Uri 做百分号编码。
Uri _resolve(String base, String path) {
  final b = Uri.parse(base.trim());
  final segs = <String>[
    ...b.pathSegments.where((s) => s.isNotEmpty),
    ...path.split('/').where((s) => s.isNotEmpty),
  ];
  return b.replace(pathSegments: segs, query: '', fragment: '');
}

/// 相对路径里的各级父目录（不含根地址自带目录），用于 MKCOL
List<Uri> _parentDirs(String base, String path) {
  final b = Uri.parse(base.trim());
  final acc = b.pathSegments.where((s) => s.isNotEmpty).toList();
  final parts = path.split('/').where((s) => s.isNotEmpty).toList();
  final out = <Uri>[];
  for (var i = 0; i < parts.length - 1; i++) {
    acc.add(parts[i]);
    out.add(
      b.replace(pathSegments: List<String>.of(acc), query: '', fragment: ''),
    );
  }
  return out;
}

Map<String, Map<String, dynamic>> _normalize(dynamic src) {
  final out = <String, Map<String, dynamic>>{};
  if (src is! Map) return out;
  src.forEach((k, v) {
    if (v is Map) out[k.toString()] = Map<String, dynamic>.from(v);
  });
  return out;
}

int _time(Map<String, dynamic> m) => (m['time'] as num?)?.toInt() ?? 0;

Map<String, dynamic> _newer(
  Map<String, dynamic> a,
  Map<String, dynamic> b,
) => _time(a) >= _time(b) ? a : b;

/// 历史条目字段级合并：LWW 基础上，「看到哪一集」取两端最大集号
/// （连同线路/进度一并带过来），片头/片尾记忆按「最后一次显式标记」
/// 取（清除标记也能传播）。升级前的旧记录没有标记时间戳时退化为
/// 「保留非零记忆」的保守策略，不让另一台没标记的设备把片头抹掉。
Map<String, dynamic> _mergeHistoryEntry(
  Map<String, dynamic> a,
  Map<String, dynamic> b,
) {
  final win = _newer(a, b);
  final out = Map<String, dynamic>.from(win);

  final ai = (a['episodeIndex'] as num?)?.toInt() ?? 0;
  final bi = (b['episodeIndex'] as num?)?.toInt() ?? 0;
  if (ai != bi) {
    final src = bi > ai ? b : a;
    for (final f in const [
      'episodeIndex',
      'lineIndex',
      'position',
      'duration',
    ]) {
      if (src[f] != null) out[f] = src[f];
    }
  }

  for (final f in const ['headSkip', 'tailSkip']) {
    final atField = '${f}At';
    final aAt = (a[atField] as num?)?.toInt() ?? 0;
    final bAt = (b[atField] as num?)?.toInt() ?? 0;
    if (aAt == 0 && bAt == 0) {
      final wv = (win[f] as num?)?.toInt() ?? 0;
      if (wv <= 0) {
        final other = identical(win, a) ? b : a;
        final ov = (other[f] as num?)?.toInt() ?? 0;
        if (ov > 0) out[f] = ov;
      }
    } else {
      final src = aAt >= bAt ? a : b;
      out[f] = src[f];
      out[atField] = src[atField];
    }
  }
  return out;
}

/// base 为 null = 首次同步（并集，不删任何一端）。
/// 有 base 时按三路语义传播删除；某端在删除后又有新改动则保守保留，
/// 避免把另一端刚收藏的剧集误删。combine 用于历史条目的字段级合并。
Map<String, Map<String, dynamic>> _merge(
  Map<String, Map<String, dynamic>>? base,
  Map<String, Map<String, dynamic>> local,
  Map<String, Map<String, dynamic>> remote, {
  Map<String, dynamic> Function(
    Map<String, dynamic> a,
    Map<String, dynamic> b,
  )?
  combine,
}) {
  Map<String, dynamic> pick(
    Map<String, dynamic> a,
    Map<String, dynamic> b,
  ) => combine == null ? _newer(a, b) : combine(a, b);

  final out = <String, Map<String, dynamic>>{};
  final keys = <String>{...local.keys, ...remote.keys};
  if (base == null) {
    for (final k in keys) {
      final l = local[k];
      final r = remote[k];
      out[k] = (l != null && r != null) ? pick(l, r) : (l ?? r)!;
    }
    return out;
  }
  keys.addAll(base.keys);
  for (final k in keys) {
    final b = base[k];
    final l = local[k];
    final r = remote[k];
    if (l == null && r == null) continue; // 两端都已删除
    if (b == null) {
      // base 里没有：至少一端新增
      out[k] = (l != null && r != null) ? pick(l, r) : (l ?? r)!;
      continue;
    }
    if (l == null) {
      // 本地删了；远端相对 base 有更新则保守保留
      if (r != null && _time(r) > _time(b)) out[k] = r;
      continue;
    }
    if (r == null) {
      // 远端删了；本地相对 base 有更新则保守保留
      if (_time(l) > _time(b)) out[k] = l;
      continue;
    }
    out[k] = pick(l, r);
  }
  return out;
}

/// 一次 py 源 WebDAV 同步的结果摘要。
class PyWebDavSyncResult {
  const PyWebDavSyncResult({
    required this.pulled,
    required this.dropped,
    required this.pushed,
    required this.total,
    required this.remoteCreated,
  });

  /// 从远端拉取到本地的新 py 源数
  final int pulled;

  /// 本地被移除的 py 源数（远端删除传播过来）
  final int dropped;

  /// 本地上传给远端的新 py 源数
  final int pushed;

  /// 合并后本地 py 源总数
  final int total;

  /// 远端文件原本不存在（首次创建）
  final bool remoteCreated;

  String get summary {
    final parts = <String>[];
    if (pulled > 0) parts.add('拉取 py 源 $pulled 个');
    if (dropped > 0) parts.add('移除 py 源 $dropped 个');
    if (pushed > 0) parts.add('上传 py 源 $pushed 个');
    if (parts.isEmpty) parts.add('py 源无变化');
    if (remoteCreated) parts.add('已创建远端文件');
    return 'py 源同步完成：${parts.join('，')}';
  }
}

/// WebDAV py 源同步（2026-12-22）：与 [WebDavSyncService] 共用服务器地址 /
/// 账号 / 密码与三路合并算法，但使用**独立的远端文件**与**独立同步水位**，
/// 只同步本地 py 源（`<sdcard>/dsplayer/spider/hipy/` 下 .py/.pyc/.so），
/// 绝不触碰收藏与观看记录。
///
/// 远端文件是 JSON 快照：
/// `{"version":1,"updatedAt":...,"sources":{"<相对路径>":{"name":...,"time":...,"size":...,"content":"<base64>"}}}`。
/// 以文件修改时间 [time] 做 LWW 三路合并，新增/修改/删除都能在两端传播。
class PyWebDavSyncService extends GetxService {
  static PyWebDavSyncService get to => Get.find();

  /// 默认远端相对路径（与收藏的 favorites.json 分开，互不覆盖）
  static const String defaultPath = 'dsplayer/py_sources.json';

  final syncing = false.obs;

  bool get configured =>
      Pref.webdavUrl.trim().isNotEmpty && Pref.webdavUser.trim().isNotEmpty;

  String get remotePath =>
      Pref.webdavPyPath.trim().isEmpty ? defaultPath : Pref.webdavPyPath.trim();

  DateTime? get lastSyncAt {
    final t = Pref.webdavPyLastSyncAt;
    return t > 0 ? DateTime.fromMillisecondsSinceEpoch(t) : null;
  }

  Future<PyWebDavSyncResult> sync() async {
    if (!configured) throw const FormatException('尚未配置 WebDAV');
    if (syncing.value) throw StateError('同步正在进行');
    syncing.value = true;
    try {
      return await _syncInternal();
    } on DioException catch (e) {
      throw FormatException('网络连接失败：${e.message ?? e.type.name}');
    } finally {
      syncing.value = false;
    }
  }

  Future<PyWebDavSyncResult> _syncInternal() async {
    final baseUrl = Pref.webdavUrl.trim();
    final user = Pref.webdavUser.trim();
    final pass = Pref.webdavPassword;
    final path = remotePath;
    final auth = 'Basic ${base64Encode(utf8.encode('$user:$pass'))}';
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 20),
        sendTimeout: const Duration(seconds: 30),
        validateStatus: (s) => s != null && s < 500,
        headers: {'Authorization': auth},
      ),
    );
    final url = _resolve(baseUrl, path).toString();

    // 1) 拉远端 py 源快照
    final remote = <String, Map<String, dynamic>>{};
    var remoteExists = false;
    final getResp = await dio.get<String>(
      url,
      options: Options(
        responseType: ResponseType.plain,
        headers: {'Authorization': auth},
      ),
    );
    final getCode = getResp.statusCode ?? 0;
    if (getCode == 200) {
      remoteExists = true;
      final body = getResp.data?.toString().trim() ?? '';
      if (body.isNotEmpty) {
        final decoded = jsonDecode(body);
        if (decoded is! Map || decoded['sources'] is! Map) {
          throw const FormatException('远端文件不是 py 源快照（缺少 sources）');
        }
        remote.addAll(_normalize(decoded['sources']));
      }
    } else if (getCode == 404 || getCode == 409) {
      remoteExists = false;
    } else if (getCode == 401 || getCode == 403) {
      throw FormatException('WebDAV 账号或密码错误（HTTP $getCode）');
    } else {
      throw FormatException('读取远端失败（HTTP $getCode）');
    }

    // 2) 本机 py 源文件 + 上次同步水位（base）
    final local = await _readLocalPySources();
    Map<String, Map<String, dynamic>>? base;
    final saved = Pref.webdavPyBaseSnapshot;
    if (saved.isNotEmpty) {
      try {
        final decoded = jsonDecode(saved);
        if (decoded is Map && decoded['sources'] is Map) {
          base = _normalize(decoded['sources']);
        }
      } catch (_) {
        // 水位损坏按首次同步处理（并集，不删任何一端）
      }
    }

    final merged = _merge(base, local, remote);
    final pulled = merged.keys.where((k) => !local.containsKey(k)).length;
    final dropped = local.keys.where((k) => !merged.containsKey(k)).length;
    final pushed = merged.keys.where((k) => !remote.containsKey(k)).length;

    // 3) 写回本地文件（含删除传播），再触发站点扫描入库
    _applyLocalPySources(merged, local);
    await SiteController.to.syncPyLocalSources(force: true);

    // 4) 推回远端；409/404 逐级 MKCOL 后重试
    final payload = jsonEncode({
      'version': 1,
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
      'sources': merged,
    });
    Future<int> putOnce() async {
      final r = await dio.put<String>(
        url,
        data: payload,
        options: Options(
          responseType: ResponseType.plain,
          headers: {
            'Authorization': auth,
            'Content-Type': 'application/json; charset=utf-8',
          },
        ),
      );
      return r.statusCode ?? 0;
    }

    var putCode = await putOnce();
    if (putCode == 409 || putCode == 404) {
      for (final dir in _parentDirs(baseUrl, path)) {
        try {
          await dio.request(
            dir.toString(),
            options: Options(
              method: 'MKCOL',
              headers: {'Authorization': auth},
            ),
          );
        } catch (_) {
          // 405/403 忽略，以最终 PUT 状态码为准
        }
      }
      putCode = await putOnce();
    }
    if (putCode == 401 || putCode == 403) {
      throw FormatException('WebDAV 账号或密码错误（HTTP $putCode）');
    }
    if (putCode < 200 || putCode >= 300) {
      throw FormatException('上传远端失败（HTTP $putCode）');
    }

    // 5) 记录独立水位
    Pref.webdavPyBaseSnapshot = jsonEncode({'sources': merged});
    Pref.webdavPyLastSyncAt = DateTime.now().millisecondsSinceEpoch;

    return PyWebDavSyncResult(
      pulled: pulled,
      dropped: dropped,
      pushed: pushed,
      total: merged.length,
      remoteCreated: !remoteExists,
    );
  }

  /// 读取本地 py 源文件为「相对路径 → 快照条目」；与 PySourceStore 扫描规则一致
  /// （递归 2 层、跳过 __pycache__/.tmp、PC 跳过 .so）。
  static Future<Map<String, Map<String, dynamic>>> _readLocalPySources() async {
    final dir = Directory(PySourceStore.localDirPath);
    if (!dir.existsSync()) return <String, Map<String, dynamic>>{};
    final root = dir.path.replaceAll(r'\', '/');
    final out = <String, Map<String, dynamic>>{};
    for (final f in listFilesDeep(dir, maxDepth: 2)) {
      final p = f.path.replaceAll(r'\', '/');
      if (!PyBinarySource.isSourceName(p) || p.endsWith('.tmp')) continue;
      if (PlatformUtils.isWindows && p.toLowerCase().endsWith('.so')) continue;
      final rel = p.startsWith('$root/')
          ? p.substring(root.length + 1)
          : f.uri.pathSegments.last;
      final stat = f.statSync();
      final bytes = await f.readAsBytes();
      out[rel] = {
        'name': rel,
        'time': stat.modified.millisecondsSinceEpoch,
        'size': bytes.length,
        'content': base64Encode(bytes),
      };
    }
    return out;
  }

  /// 按合并结果写回本地：删除远端已删、写入远端胜出的新/更新文件。
  static void _applyLocalPySources(
    Map<String, Map<String, dynamic>> merged,
    Map<String, Map<String, dynamic>> local,
  ) {
    final dir = Directory(PySourceStore.localDirPath)
      ..createSync(recursive: true);
    for (final rel in local.keys) {
      if (merged.containsKey(rel)) continue;
      final f = File('${dir.path}/$rel');
      if (f.existsSync()) f.deleteSync();
    }
    for (final entry in merged.entries) {
      final content = entry.value['content']?.toString();
      if (content == null) continue;
      final localEntry = local[entry.key];
      if (localEntry != null && _time(localEntry) >= _time(entry.value)) {
        continue; // 本地胜出，文件内容本就是最新
      }
      final f = File('${dir.path}/${entry.key}');
      f.parent.createSync(recursive: true);
      f.writeAsBytesSync(base64Decode(content));
    }
  }
}
