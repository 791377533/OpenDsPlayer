import 'dart:async';
import 'dart:convert' show base64Url, utf8;
import 'dart:io';

import 'package:crypto/crypto.dart' show sha1;
import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/utils/path_utils.dart' show tmpDirPath;

/// 短剧预载：把后续（时长在档位内的）视频字节提前落盘，切集时走本机回环代理读缓存。
///
/// 设计要点（docs/ui/SHORT-DRAMA-PRELOAD-DESIGN.md）：
/// - 支持一次预载多集；每集字节预算独立，总预算由调用方按剩余集数传入；
/// - MP4/渐进流整文件缓存，带 Range 透传；未命中时透明回源，不阻断播放；
/// - m3u8 按清单逐分片缓存，代理把清单内分片 URL 改写成回环代理地址，
///   Exo/MPV 的分片请求同样命中缓存（防盗链头随代理 URL 携带）；
/// - 缓存目录 `<tmp>/video_preload`，键 = sha1(url + 归一化请求头)，
///   元信息写同名 .json（done/bytes/type）；
/// - 单集字节上限按「时长上限 × 4MB/分钟」估算（约 0.5 Mbps），
///   命中前不替用户做流量决策；本服务不新增任何 pub 依赖。
abstract final class VideoPreloadService {
  static const int _defaultMaxBytes = 96 * 1024 * 1024;
  /// 多集预载硬上限（20GB）——真正的总量闸门是用户在设置页填的
  /// 「缓存大小上限」（Pref.shortDramaPreloadMaxMb），这里只做兜底防溢出。
  static const int _maxTotalBytes = 20 * 1024 * 1024 * 1024;
  /// 当前批次预算，由 warm() 写入，_evict()/_passthrough() 读取。
  static int _totalBudgetBytes = _defaultMaxBytes;
  static int _perEpisodeBytes = _defaultMaxBytes;
  static final RegExp _keyRe = RegExp(r'^[a-f0-9]{40}$');
  static final Set<String> _warming = <String>{};
  static HttpServer? _server;
  static Future<int>? _starting;

  /// 单集实时下载进度（key → 已下字节/总字节）。_saveResponse 边下边更新，
  /// 详情页进度条据此把「缓存到哪就绿到哪」画出来（不再等整集落盘）。
  /// 纯内存态：App 重启后未完成的 .part 无进度记录，退化为 0，重新起播即重下。
  static final Map<String, _DownloadProgress> _progress =
      <String, _DownloadProgress>{};

  /// m3u8 清单键 → 分片信息（EXTINF 时长 + 缓存键 + 已落盘字节）。
  /// warm() 拉到清单立即登记，进度条据此按「已缓存分片时长 + 下载中分片
  /// 比例」实时标绿——MP4 走 Content-Length，m3u8 走 EXTINF 时长加权。
  /// 内存态；清单 meta 同步落盘，重启后 ready 判定仍可还原。
  static final Map<String, List<_SegmentInfo>> _segmentsByPlaylist =
      <String, List<_SegmentInfo>>{};

  /// 「已落盘完成」判定的内存缓存。图片序列 m3u8 单集可上千个分片，进度
  /// ticker 每 400ms 调 cachedFraction() 遍历所有分片；若每片都做 existsSync
  /// +lengthSync+读 meta+JSON 解析（2 次 stat + 1 次读 + 1 次解析），主
  /// isolate 会被同步 IO 拖死——表现「超分选禁用/效率仍卡」（2026-12-08 实测，
  /// 1.27 同插件不卡）。所有缓存文件写/删都经由本服务，写盘时置 true、
  /// 删除时移除，故内存态即权威；进程重启自然清零并回盘重建。
  static final Map<String, bool> _readyMem = <String, bool>{};

  /// meta JSON 的内存缓存（同上，避免每个分片每次都读盘 + JSON 解析）。
  static final Map<String, Map<String, dynamic>?> _metaMem =
      <String, Map<String, dynamic>?>{};

  /// 缓存目录字节账本：只在首次访问回盘统计一次，之后由写/删增量维护。
  /// 避免 _evict 每落一个分片就 listSync 整个目录 + 逐文件 stat/sort。
  static int _cacheBytesLedger = 0;
  static bool _cacheBytesLedgerReady = false;
  static int get _cacheBytesTracked {
    if (!_cacheBytesLedgerReady) {
      _cacheBytesLedger = cacheSizeBytes();
      _cacheBytesLedgerReady = true;
    }
    return _cacheBytesLedger;
  }

  /// 上次真正扫描目录做淘汰的时间。预算未超直接跳过；超了也至少间隔 2s
  /// 再扫一次，留给账本追赶的时间，避免高频 listSync。
  static DateTime _lastEvictAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// 缓存代际：每次 clearCache()/淘汰实际删文件时递增。
  /// DetailController 据此感知「磁盘字节已不在」，清掉内存里的 _prefetched/
  /// cachedEpisodes 标记并重新触发预载队列——否则清缓存/淘汰后队列误以为
  /// 所有集都处理完了，再也不往后缓存（用户表现的「清除后不恢复」）。
  static int cacheGeneration = 0;

  /// 取消代际：离开播放页时由 DetailController.onClose 调 [cancelActive] 递增。
  /// warm()/_saveResponse 记录进入时的代际，下载循环中一旦发现变化立刻放弃
  /// 落盘并关闭连接——避免用户返回/删收藏后仍在后台把整集下完。
  static int cancelGeneration = 0;

  /// 请求中止全部在飞下载。已在磁盘的字节不动；在飞 part 会因代际校验被丢弃。
  static void cancelActive() => cancelGeneration++;

  /// 累计下载字节（所有 warm 任务的真实网络流量之和，单调增）。
  /// 桌面 MDK 内核没有 mpv 的 cache-speed 属性，NetSpeedMonitor 按秒差分
  /// 本计数得到实时下载速率，供 OSD 网速显示（MPV 仍走 cache-speed）。
  static int totalDownloadedBytes = 0;

  /// 缓存变化（清理/淘汰）后的监听者：详情页据此立即重启预载队列，
  /// 不必等下次起播/切集。注册方在 dispose 时务必注销。
  static final Set<void Function()> _cacheListeners = <void Function()>{};
  static void addCacheListener(void Function() l) => _cacheListeners.add(l);
  static void removeCacheListener(void Function() l) =>
      _cacheListeners.remove(l);
  static void _notifyCacheChanged() {
    for (final l in _cacheListeners.toList()) {
      try {
        l();
      } catch (_) {}
    }
  }

  /// 缓存根目录。单测未跑 main() 时 tmpDirPath 未初始化，落系统临时目录。
  static String get cacheRoot {
    try {
      return '$tmpDirPath${Platform.pathSeparator}video_preload';
    } catch (_) {
      // 单测/工具直入 main() 未初始化 tmpDirPath：落系统临时目录
      return '${Directory.systemTemp.path}${Platform.pathSeparator}'
          'video_preload_test';
    }
  }

  static File _file(String name) =>
      File('$cacheRoot${Platform.pathSeparator}$name');

  /// 缓存键：URL + 小写排序后的请求头（防盗链头不同视为不同资源）。
  static String cacheKey(String url, Map<String, String> headers) {
    final keys = headers.keys.toList()..sort();
    final buf = StringBuffer(url);
    for (final k in keys) {
      buf
        ..write('\n')
        ..write(k.toLowerCase())
        ..write('=')
        ..write(headers[k] ?? '');
    }
    return sha1.convert(utf8.encode(buf.toString())).toString();
  }

  /// 时长上限 → 单集预载字节预算（4MB/分钟 ≈ 0.5 Mbps 的短剧档）。
  /// 上限放宽到 6000 分钟（100 小时），跟随设置页可输入的分钟数。
  static int maxBytesForMinutes(int minutes) {
    final m = minutes.clamp(1, 6000);
    return m * 4 * 1024 * 1024;
  }

  /// 开启判定：已知本集时长且不超过档位才预载（短剧场景）。
  static bool shouldPreload({
    required int currentSeconds,
    required int limitMinutes,
  }) {
    final limit = limitMinutes.clamp(1, 6000);
    return currentSeconds > 0 && currentSeconds <= limit * 60;
  }

  /// 渐进流无法在起播前知道时长，用 HEAD 的 Content-Length 做预算过滤：
  /// 超过单集字节预算的集直接跳过，避免先下载再丢弃。m3u8 由 warm() 按
  /// EXTINF 精确判定；探测失败一律放行（不因探测能力缺失阻断预载）。
  static Future<bool> withinBudget(
    String url,
    Map<String, String> headers,
    int maxBytes,
  ) async {
    if (isPlaylistUrl(url)) return true;
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return false;
    }
    final client = HttpClient()..idleTimeout = const Duration(seconds: 10);
    try {
      final req = await client.openUrl('HEAD', uri)
        ..followRedirects = true
        ..maxRedirects = 5;
      headers.forEach(req.headers.set);
      final resp = await req.close().timeout(const Duration(seconds: 10));
      final len = int.tryParse(
          resp.headers.value(HttpHeaders.contentLengthHeader) ?? '');
      await resp.drain<Object?>();
      return len == null || len <= maxBytes;
    } catch (_) {
      return true;
    } finally {
      client.close();
    }
  }

  /// m3u8（含 m3u）识别：清单走逐分片预载分支。
  static bool isPlaylistUrl(String url) {
    final p = url.split('?').first.toLowerCase();
    return p.endsWith('.m3u8') || p.endsWith('.m3u');
  }

  /// 清单 EXTINF 总时长（秒，取整）。
  static int playlistSeconds(String text) {
    final re = RegExp(r'#EXTINF:\s*([\d.]+)', caseSensitive: false);
    var total = 0.0;
    for (final m in re.allMatches(text)) {
      total += double.tryParse(m.group(1) ?? '') ?? 0;
    }
    return total.round();
  }

  /// 渐进 MP4 的时长（秒）：扫描顶层 box 找 moov→mvhd，读 timescale/duration。
  /// faststart（moov 在头）与 moov 在尾都支持；解析不出返回 null（不阻断预载）。
  /// 用于「时长上限对 MP4 也生效」：下载落盘后据此判定超档位即删除。
  static int? mp4DurationSeconds(File file) {
    try {
      final raf = file.openSync();
      try {
        final size = raf.lengthSync();
        var pos = 0;
        while (pos + 8 <= size) {
          raf.setPositionSync(pos);
          final hdr = raf.readSync(8);
          var boxSize = _be32(hdr, 0);
          var headerLen = 8;
          if (boxSize == 1) {
            final ext = raf.readSync(8);
            boxSize = _be64(ext, 0);
            headerLen = 16;
          } else if (boxSize == 0) {
            boxSize = size - pos;
          }
          if (boxSize < headerLen || pos + boxSize > size) return null;
          final type = String.fromCharCodes(hdr.sublist(4, 8));
          if (type == 'moov') {
            final dur = _mvhdDuration(raf, pos + headerLen, pos + boxSize);
            if (dur != null) return dur;
          }
          pos += boxSize;
        }
      } finally {
        raf.closeSync();
      }
    } catch (_) {}
    return null;
  }

  static int? _mvhdDuration(RandomAccessFile raf, int start, int end) {
    var p = start;
    while (p + 8 <= end) {
      raf.setPositionSync(p);
      final hdr = raf.readSync(8);
      var sz = _be32(hdr, 0);
      var hl = 8;
      if (sz == 1) {
        final ext = raf.readSync(8);
        sz = _be64(ext, 0);
        hl = 16;
      } else if (sz == 0) {
        sz = end - p;
      }
      if (sz < hl || p + sz > end) return null;
      final type = String.fromCharCodes(hdr.sublist(4, 8));
      if (type == 'mvhd') {
        raf.setPositionSync(p + hl);
        final ver = raf.readSync(1).first;
        // rest 从 flags 起：v0 = flags(3)+creation(4)+mod(4)+timescale(4)+duration(4)=19B
        // v1 = flags(3)+creation(8)+mod(8)+timescale(4)+duration(8)=31B
        final rest = raf.readSync(ver == 1 ? 31 : 19);
        final tsOff = ver == 1 ? 19 : 11;
        final durOff = tsOff + 4;
        final ts = _be32(rest, tsOff);
        final du = ver == 1 ? _be64(rest, durOff) : _be32(rest, durOff);
        return ts > 0 ? (du / ts).round() : null;
      }
      p += sz;
    }
    return null;
  }

  static int _be32(List<int> b, int o) =>
      (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];

  static int _be64(List<int> b, int o) =>
      (_be32(b, o) << 32) | _be32(b, o + 4);

  /// 是否已完整预载（元信息 done=true 且文件非空）。
  static bool isReady(String url, Map<String, String> headers) =>
      isKeyReady(cacheKey(url, headers));

  /// 当前缓存进度 0.0~1.0（进度条实时标绿用）。整集已落盘 = 1.0；
  /// 下载中 = 已下字节/总字节；无记录 = 0。调用方乘本集时长换算成秒。
  /// m3u8 没有单一 Content-Length：按 EXTINF 时长加权聚合各分片进度。
  static double cachedFraction(String url, Map<String, String> headers) =>
      cachedFractionFor(cacheKey(url, headers));

  static double cachedFractionFor(String key) {
    if (!_keyRe.hasMatch(key)) return 0;
    if (isKeyReady(key)) return 1.0;
    var infos = _segmentsByPlaylist[key];
    if (infos == null || infos.isEmpty) {
      final meta = _readMeta(key);
      if (meta != null && meta['playlist'] == true) {
        infos = _decodeSegments(meta['segments']);
        if (infos.isNotEmpty) _segmentsByPlaylist[key] = infos;
      }
    }
    if (infos == null || infos.isEmpty) {
      final p = _progress[key];
      if (p == null || p.total <= 0 || p.bytes <= 0) return 0;
      return (p.bytes / p.total).clamp(0.0, 1.0);
    }
    var totalSeconds = 0.0;
    var cachedSeconds = 0.0;
    var totalBytes = 0;
    var cachedBytes = 0;
    for (final s in infos) {
      final sec = s.seconds > 0 ? s.seconds : 10;
      totalSeconds += sec;
      final p = _progress[s.key];
      var frac = 0.0;
      if (isKeyReady(s.key)) {
        frac = 1.0;
      } else if (p != null && p.total > 0 && p.bytes > 0) {
        frac = (p.bytes / p.total).clamp(0.0, 1.0);
      }
      cachedSeconds += sec * frac;
      // 清单没写 EXTINF 时退回字节口径，至少保证进度单调增长。
      final size = s.bytes > 0 ? s.bytes : (p?.total ?? 0);
      if (size > 0) {
        totalBytes += size;
        cachedBytes += (size * frac).round();
      }
    }
    final fraction = totalSeconds > 0
        ? cachedSeconds / totalSeconds
        : (totalBytes > 0 ? cachedBytes / totalBytes : 0.0);
    return fraction.clamp(0.0, 1.0);
  }

  static Map<String, dynamic>? _readMeta(String key) {
    if (!_keyRe.hasMatch(key)) return null;
    // 只缓存「读到过的」meta：null 不缓存，兼容直写磁盘的测试与外部改动。
    final cached = _metaMem[key];
    if (cached != null) return cached;
    Map<String, dynamic>? result;
    final f = _file('$key.json');
    if (f.existsSync()) {
      try {
        final v = JsonUtils.parseStrict(f.readAsStringSync());
        if (v is Map) result = v.cast<String, dynamic>();
      } catch (_) {}
    }
    if (result != null) _metaMem[key] = result;
    return result;
  }

  static List<_SegmentInfo> _decodeSegments(Object? raw) {
    if (raw is! List) return const <_SegmentInfo>[];
    final out = <_SegmentInfo>[];
    for (final e in raw) {
      if (e is! Map) continue;
      final k = e['k']?.toString() ?? '';
      if (!_keyRe.hasMatch(k)) continue;
      out.add(_SegmentInfo(
        '',
        k,
        (num.tryParse(e['s']?.toString() ?? '') ?? 0).toDouble(),
        (num.tryParse(e['b']?.toString() ?? '') ?? 0).toInt(),
      ));
    }
    return out;
  }

  static List<Map<String, dynamic>> _encodeSegments(
          List<_SegmentInfo> infos) =>
      infos
          .map((s) => <String, dynamic>{'k': s.key, 's': s.seconds, 'b': s.bytes})
          .toList();

  /// 清单元信息：playlist 标记让代理知道 .bin 里存的是 m3u8 文本而非视频。
  static void _writePlaylistMeta(
    String key, {
    required bool done,
    required List<_SegmentInfo> infos,
    required String type,
    required int bytes,
    String? variant,
  }) {
    Directory(cacheRoot).createSync(recursive: true);
    final mime = type.trim().isEmpty ? 'application/vnd.apple.mpegurl' : type;
    final meta = <String, dynamic>{
      'done': done,
      'playlist': true,
      'type': mime,
      'bytes': bytes,
      'segments': _encodeSegments(infos),
    };
    if (variant != null) meta['variant'] = variant;
    _file('$key.json').writeAsStringSync(JsonUtils.encode(meta));
    // 清单内容/变体可能变化：失效该 key 的改写缓存（端口后缀保留匹配）。
    _playlistWire.removeWhere((k, _) => k.startsWith('$key@'));
    _metaMem[key] = meta;
    // 清单 done 状态变化（下载中 false → 完成 true）即时同步 ready 判定。
    if (done) {
      _readyMem[key] = true;
    } else {
      _readyMem.remove(key);
    }
  }

  /// 解析 m3u8 分片与 EXTINF 时长（未标注的按 10 秒兜底）。
  static List<_SegmentInfo> _parseSegments(
    String text,
    Uri base,
    Map<String, String> headers,
  ) {
    final out = <_SegmentInfo>[];
    var seconds = 0.0;
    for (final line in text.split('\n')) {
      final raw = line.trim();
      if (raw.isEmpty) continue;
      if (raw.startsWith('#')) {
        if (raw.toUpperCase().startsWith('#EXTINF:')) {
          final v = raw.substring(8).split(',').first.trim();
          seconds = double.tryParse(v) ?? 0;
        }
        continue;
      }
      final abs = base.resolve(raw).toString();
      out.add(_SegmentInfo(abs, cacheKey(abs, headers), seconds));
      seconds = 0;
    }
    return out;
  }

  /// 多码率主清单：只缓存第一条变体，避免把变体 m3u8 当 ts 分片下载。
  static String? _firstVariant(String text, Uri base) {
    final lines = text.split('\n');
    for (var i = 0; i < lines.length; i++) {
      if (!lines[i].trim().toUpperCase().startsWith('#EXT-X-STREAM-INF')) {
        continue;
      }
      for (var j = i + 1; j < lines.length; j++) {
        final raw = lines[j].trim();
        if (raw.isEmpty || raw.startsWith('#')) continue;
        return base.resolve(raw).toString();
      }
    }
    return null;
  }

  static bool isKeyReady(String key) {
    if (!_keyRe.hasMatch(key)) return false;
    // 只缓存 true：下载中/未落盘的分片每 400ms 都会被 ticker 再问一次，
    // 若连 false 也缓存，直写磁盘的测试与外部改动就拿不到最新状态。
    if (_readyMem[key] == true) return true;
    final f = _file('$key.bin');
    if (!f.existsSync() || f.lengthSync() <= 0) return false;
    final meta = _readMeta(key);
    final ready = meta != null && meta['done'] == true;
    if (ready) _readyMem[key] = true;
    return ready;
  }

  /// 已缓存字节数（只计 .bin，元信息忽略）。
  static int cacheSizeBytes() {
    final dir = Directory(cacheRoot);
    if (!dir.existsSync()) return 0;
    var total = 0;
    for (final entity in dir.listSync()) {
      if (entity is File && entity.path.endsWith('.bin')) {
        total += entity.lengthSync();
      }
    }
    return total;
  }

  /// 清空短剧预载缓存，返回释放字节数。在飞下载无法取消，落盘会被拦截。
  static int clearCache() {
    final dir = Directory(cacheRoot);
    if (!dir.existsSync()) return 0;
    var freed = 0;
    for (final entity in dir.listSync()) {
      if (entity is File &&
          (entity.path.endsWith('.bin') ||
              entity.path.endsWith('.part') ||
              entity.path.endsWith('.json'))) {
        if (entity.path.endsWith('.bin')) freed += entity.lengthSync();
        try {
          entity.deleteSync();
        } catch (_) {}
      }
    }
    _progress.clear();
    _segmentsByPlaylist.clear();
    _readyMem.clear();
    _metaMem.clear();
    _playlistWire.clear();
    _encodedHeaders.clear();
    // 账本清零并标为已初始化：全目录刚被清空，无需再回盘统计。
    _cacheBytesLedger = 0;
    _cacheBytesLedgerReady = true;
    if (freed > 0) {
      cacheGeneration++;
      _notifyCacheChanged();
    }
    return freed;
  }

  /// 删除单集缓存字节（播放推进后清理已看过的集，腾出空间给后续集滚动缓存）。
  /// m3u8 的分片各用独立键，按清单 meta 把分片一起删掉，不留孤儿字节；
  /// 释放成功递增代际并通知监听者，让预载队列据此续跑。
  static int removeCache(String url, Map<String, String> headers) {
    final key = cacheKey(url, headers);
    final infos = _decodeSegments(_readMeta(key)?['segments']);
    var freed = 0;
    for (final s in infos) {
      freed += _removeKeyFiles(s.key);
    }
    freed += _removeKeyFiles(key);
    _segmentsByPlaylist.remove(key);
    if (freed > 0) {
      cacheGeneration++;
      _notifyCacheChanged();
    }
    return freed;
  }

  /// 按缓存键删除单集字节。key 必须是 40 位 sha1，非法键不删任何文件。
  static int removeKey(String key) {
    if (!_keyRe.hasMatch(key)) return 0;
    final freed = _removeKeyFiles(key);
    _segmentsByPlaylist.remove(key);
    if (freed > 0) {
      cacheGeneration++;
      _notifyCacheChanged();
    }
    return freed;
  }

  /// 只删文件与内存进度，不触发代际/监听（批量删除由调用方统一收口）。
  static int _removeKeyFiles(String key) {
    if (!_keyRe.hasMatch(key)) return 0;
    var freed = 0;
    final bin = _file('$key.bin');
    if (bin.existsSync()) {
      freed += bin.lengthSync();
      try {
        bin.deleteSync();
      } catch (_) {}
    }
    for (final suffix in const <String>['.json', '.part']) {
      final f = _file('$key$suffix');
      if (f.existsSync()) {
        try {
          f.deleteSync();
        } catch (_) {}
      }
    }
    _progress.remove(key);
    _readyMem.remove(key);
    _metaMem.remove(key);
    _segmentsByPlaylist.remove(key);
    if (_cacheBytesLedgerReady && freed > 0) {
      _cacheBytesLedger = _cacheBytesLedger - freed;
      if (_cacheBytesLedger < 0) _cacheBytesLedger = 0;
    }
    return freed;
  }

  /// 回环代理端口（懒启动，应用进程内常驻）。
  static Future<int> ensurePort() async {
    final port = _server?.port;
    if (port != null) return port;
    return _starting ??= _start();
  }

  static Future<int> _start() async {
    try {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) => unawaited(_handle(req)));
      _server = server;
      return server.port;
    } finally {
      _starting = null;
    }
  }

  /// 改写后的 m3u8 清单字节缓存，键 = `缓存key@端口`。清单内容在同一进程内
  /// 不变（变了会走 clearCache/代际递增），端口变化靠键隔离。避免每个分片
  /// 请求都重新逐行 base64 编码整份清单。
  static final Map<String, List<int>> _playlistWire =
      <String, List<int>>{};

  /// 请求头 base64 的内存缓存：同一个 key 是「URL+头」的 sha1，头相同则
  /// 编码结果相同。图片序列 m3u8 每集上千分片共享同一组头，逐片 base64
  /// 编码 headers 是纯浪费；用 key 复用，key 本身已含头的内容哈希。
  static final Map<String, String> _encodedHeaders = <String, String>{};

  /// 播放器可消费的代理 URL：源地址与请求头随 query 携带（代理端注入）。
  static Future<String> playableUrl(
    String url,
    Map<String, String> headers,
  ) async {
    final port = await ensurePort();
    final key = cacheKey(url, headers);
    final u = base64Url.encode(utf8.encode(url));
    var h = _encodedHeaders[key];
    if (h == null) {
      h = base64Url.encode(utf8.encode(JsonUtils.encode(headers)));
      _encodedHeaders[key] = h;
    }
    return 'http://127.0.0.1:$port/vp/$key?u=$u&h=$h';
  }

  /// 预载一条直链（调用方可对后续各集依次调用）。
  /// totalBudgetBytes = 本轮多集预载的总预算；返回 true = 已完整落盘；
  /// 失败静默（真切集走正常链路）。
  static Future<bool> warm(
    String url,
    Map<String, String> headers, {
    int maxBytes = _defaultMaxBytes,
    int maxSeconds = 0,
    int totalBudgetBytes = _defaultMaxBytes,
  }) async {
    _totalBudgetBytes =
        totalBudgetBytes.clamp(maxBytes, _maxTotalBytes).toInt();
    _perEpisodeBytes = maxBytes;
    final key = cacheKey(url, headers);
    if (_warming.contains(key)) return false;
    if (isKeyReady(key)) return true;
    // 记录进入代际：离开播放页后 cancelActive() 递增，下载循环据此中止。
    final cancelGen = cancelGeneration;
    _warming.add(key);
    final client = HttpClient()..idleTimeout = const Duration(seconds: 60);
    try {
      final uri = Uri.tryParse(url);
      if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
        return false;
      }
      final req = await client.openUrl('GET', uri)
        ..followRedirects = true
        ..maxRedirects = 5;
      headers.forEach(req.headers.set);
      final resp = await req.close().timeout(const Duration(seconds: 30));
      if (isPlaylistUrl(url) && resp.statusCode == 200) {
        final text = await utf8.decoder.bind(resp).join();
        // 下一集时长可从清单 EXTINF 得知：超档位直接不缓存（对齐截图口径）
        if (maxSeconds > 0 && playlistSeconds(text) > maxSeconds) return false;
        final base = uri.resolve('.');
        final type = resp.headers.value(HttpHeaders.contentTypeHeader) ?? '';
        // 多码率主清单：递归暖第一条变体，主清单本身只存文本 + 变体地址。
        final variant = _firstVariant(text, base);
        if (variant != null) {
          final ok = await warm(
            variant,
            headers,
            maxBytes: maxBytes,
            maxSeconds: maxSeconds,
            totalBudgetBytes: _totalBudgetBytes,
          );
          if (!ok) return false;
          final variantKey = cacheKey(variant, headers);
          final infos = _segmentsByPlaylist[variantKey] ??
              _decodeSegments(_readMeta(variantKey)?['segments']);
          _segmentsByPlaylist[key] = infos;
          _writePlaylistMeta(key,
              done: true, infos: infos, type: type, bytes: 0, variant: variant);
          _file('$key.bin').writeAsStringSync(text);
          return true;
        }
        // 先登记分片再下载：ticker 立刻能按 0 起算，不出现「等首片下完才动」。
        final infos = _parseSegments(text, base, headers);
        _segmentsByPlaylist[key] = infos;
        _writePlaylistMeta(key,
            done: false, infos: infos, type: type, bytes: 0);
        var used = 0;
        var completed = 0;
        var allOk = infos.isNotEmpty;
        for (final s in infos) {
          final budget = maxBytes - used;
          if (budget <= 0) {
            allOk = false;
            break;
          }
          // 分片没有 Content-Length 时，用已下分片均长当分母，避免
          // 拿「整个缓存上限」当分母导致进度几乎不动。
          final avg = completed > 0 ? used ~/ completed : 0;
          if (!await _warmSegment(
            client,
            s.url,
            headers,
            s.key,
            budget,
            cancelGen: cancelGen,
            fallbackTotal: avg > 0 ? avg : budget,
          )) {
            allOk = false;
            break;
          }
          completed++;
          final f = _file('${s.key}.bin');
          if (f.existsSync()) {
            s.bytes = f.lengthSync();
            used += s.bytes;
          }
        }
        if (!allOk) return false;
        // 清单本体也落盘并置 done：选集面板标绿、下次起播直接命中
        // 本机代理；代理按 meta 把分片地址改写成 /vp/，分片读本地缓存。
        _file('$key.bin').writeAsStringSync(text);
        _writePlaylistMeta(key,
            done: true, infos: infos, type: type, bytes: used);
        return true;
      }
      final saved = await _saveResponse(
        resp: resp,
        key: key,
        maxBytes: maxBytes,
        cancelGen: cancelGen,
      );
      if (saved && maxSeconds > 0) {
        // 时长上限对 MP4 也生效：整集已落盘，读 moov/mvhd 拿准确时长。
        // 超档位就把刚下的字节删掉（含元信息），返回 false 让上层别贴绿标；
        // 解析不出时长（非标准 MP4/裸流）则放行，不因探测能力缺失阻断缓存。
        final bin = _file('$key.bin');
        final dur = mp4DurationSeconds(bin);
        if (dur != null && dur > maxSeconds) {
          _removeSidecars(bin);
          try {
            bin.deleteSync();
          } catch (_) {}
          return false;
        }
      }
      return saved;
    } catch (_) {
      return false;
    } finally {
      client.close();
      _warming.remove(key);
    }
  }

  static Future<bool> _warmSegment(
    HttpClient client,
    String url,
    Map<String, String> headers,
    String key,
    int maxBytes, {
    int cancelGen = 0,
    int fallbackTotal = 0,
  }) async {
    // 进入前先校验代际：离开播放页后不再发新的分片请求
    if (cancelGen != cancelGeneration) return false;
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return false;
    }
    final req = await client.openUrl('GET', uri)
      ..followRedirects = true
      ..maxRedirects = 5;
    headers.forEach(req.headers.set);
    final resp = await req.close().timeout(const Duration(seconds: 30));
    return _saveResponse(
      resp: resp,
      key: key,
      maxBytes: maxBytes,
      cancelGen: cancelGen,
      fallbackTotal: fallbackTotal,
    );
  }

  /// 响应体落盘（完整 200 才落）；超限丢弃 part，不让半文件被命中。
  static Future<bool> _saveResponse({
    required HttpClientResponse resp,
    required String key,
    required int maxBytes,
    int cancelGen = 0,
    int fallbackTotal = 0,
  }) async {
    if (resp.statusCode != 200) {
      await resp.drain<Object?>();
      return false;
    }
    Directory(cacheRoot).createSync(recursive: true);
    final part = _file('$key.part');
    final sink = part.openWrite();
    var total = 0;
    // 进度条实时标绿：以 Content-Length 为分母。拿不到长度（chunked）时
    // 回退到调用方给的估算（m3u8 用已下分片均长，MP4 用单集字节预算）。
    final declared = int.tryParse(
            resp.headers.value(HttpHeaders.contentLengthHeader) ?? '') ??
        0;
    final fallback = fallbackTotal > 0 ? fallbackTotal : maxBytes;
    _progress[key] = _DownloadProgress(0, declared > 0 ? declared : fallback);
    try {
      await for (final chunk in resp) {
        // 离开播放页后中止：丢弃半文件，不留绿标，不再下后续字节
        if (cancelGen != cancelGeneration) {
          await sink.close();
          if (part.existsSync()) part.deleteSync();
          _progress.remove(key);
          return false;
        }
        total += chunk.length;
        totalDownloadedBytes += chunk.length;
        _progress[key] = _DownloadProgress(total, declared > 0 ? declared : fallback);
        if (total > maxBytes) {
          await sink.close();
          if (part.existsSync()) part.deleteSync();
          _progress.remove(key);
          return false;
        }
        sink.add(chunk);
      }
      await sink.flush();
      await sink.close();
      final target = _file('$key.bin');
      if (target.existsSync()) target.deleteSync();
      part.renameSync(target.path);
      _writeMeta(key, <String, dynamic>{
        'done': true,
        'bytes': total,
        'type': resp.headers.value(HttpHeaders.contentTypeHeader) ?? '',
      });
      // 落盘完成：进度置满（isReady 也会返回 1.0，双保险）
      _progress[key] = _DownloadProgress(total, total);
      // 账本增量：不等下一次回盘统计就知道总量，避免每片 listSync 全目录。
      _cacheBytesLedger = _cacheBytesTracked + total;
      _evictThrottled(protectedKey: key);
      return true;
    } catch (_) {
      try {
        await sink.close();
      } catch (_) {}
      if (part.existsSync()) part.deleteSync();
      _progress.remove(key);
      return false;
    }
  }

  /// 统一写 meta 文件：磁盘 + 内存缓存一次落，避免判定与文件内容不一致。
  static void _writeMeta(String key, Map<String, dynamic> meta) {
    _file('$key.json').writeAsStringSync(JsonUtils.encode(meta));
    _metaMem[key] = meta;
    if (meta['done'] == true) {
      _readyMem[key] = true;
    } else {
      _readyMem.remove(key);
    }
  }

  /// 淘汰节流：预算未超（按内存账本判断）直接跳过全目录扫描；超预算时
  /// 也至少间隔 2s 再扫一次。分片上千时逐片 listSync+stat+sort 会占满
  /// 主 isolate，是「禁用超分仍卡」的第二个来源。
  static void _evictThrottled({String? protectedKey}) {
    if (_cacheBytesTracked <= _totalBudgetBytes) return;
    final now = DateTime.now();
    if (now.difference(_lastEvictAt).inMilliseconds < 2000) return;
    _lastEvictAt = now;
    _evict(protectedKey: protectedKey);
  }

  /// 总量超过本轮总预算时按最旧优先淘汰（LRU）。
  /// 旧实现按「最新优先」排序，结果每次都是刚下好的那一集被删掉：
  /// 缓存卡在上限附近、新集永远缓存不进去，只能手动清缓存才恢复。
  /// protectedKey 是刚落盘的集，即使时间戳相同也不会被误删。
  static void _evict({String? protectedKey}) {
    final dir = Directory(cacheRoot);
    if (!dir.existsSync()) return;
    final protectedPath =
        protectedKey == null ? null : _file('$protectedKey.bin').path;
    final files = dir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.bin'))
        .toList()
      // 关键：最旧在前，先淘汰已播过的老集
      ..sort((a, b) => a.lastModifiedSync().compareTo(b.lastModifiedSync()));
    var total = files.fold<int>(0, (sum, f) => sum + f.lengthSync());
    var evicted = false;
    for (final f in files) {
      if (total <= _totalBudgetBytes) break;
      if (protectedPath != null && f.path == protectedPath) continue;
      final key = f.uri.pathSegments.last.replaceFirst(RegExp(r'\.bin$'), '');
      final freed = f.lengthSync();
      _removeSidecars(f);
      try {
        f.deleteSync();
        total -= freed;
        evicted = true;
        _progress.remove(key);
        _readyMem.remove(key);
        _metaMem.remove(key);
        _segmentsByPlaylist.remove(key);
      } catch (_) {}
    }
    // 回盘统计校正账本（目录可能被外部改动/淘汰已删文件）
    _cacheBytesLedger = total;
    _cacheBytesLedgerReady = true;
    // 淘汰删了文件 → 代际+1，让 UI/队列同步清掉这些集的绿标并续跑预载。
    if (evicted) {
      cacheGeneration++;
      _notifyCacheChanged();
    }
  }

  static void _removeSidecars(File bin) {
    final name = bin.uri.pathSegments.last.replaceFirst(RegExp(r'\.bin$'), '');
    for (final suffix in const <String>['.json', '.part']) {
      final side = _file('$name$suffix');
      if (side.existsSync()) {
        try {
          side.deleteSync();
        } catch (_) {}
      }
    }
  }

  static Future<void> _handle(HttpRequest req) async {
    try {
      final parts = req.uri.pathSegments;
      if (parts.length < 2 || parts.first != 'vp' || !_keyRe.hasMatch(parts[1])) {
        _text(req, 400, 'bad preload key');
        return;
      }
      final key = parts[1];
      final q = req.uri.queryParameters;
      final rawUrl = q['u'];
      final rawHeaders = q['h'];
      if (rawUrl == null || rawHeaders == null) {
        _text(req, 400, 'missing preload params');
        return;
      }
      final url = utf8.decode(base64Url.decode(rawUrl));
      final headers = _decodeHeaders(rawHeaders);
      if (isKeyReady(key)) {
        final meta = _readMeta(key);
        if (meta != null && meta['playlist'] == true) {
          await _servePlaylist(req, key, url, headers, meta);
        } else {
          await _serveFile(req, _file('$key.bin'), _metaType(key));
        }
        return;
      }
      await _passthrough(req, url, headers, key);
    } catch (e) {
      _text(req, 502, 'video preload failed: $e');
    }
  }

  static Map<String, String> _decodeHeaders(String raw) {
    final out = <String, String>{};
    try {
      final v = JsonUtils.parseStrict(utf8.decode(base64Url.decode(raw)));
      if (v is Map) {
        v.forEach((k, value) => out[k.toString()] = value.toString());
      }
    } catch (_) {}
    return out;
  }

  static String _metaType(String key) {
    // 走内存缓存的 _readMeta：分片每请求一次就读盘+解析一次 JSON 同样是
    // 图片序列卡顿来源之一；playlist 的 meta 由 _writeMeta/_writePlaylistMeta
    // 写入时已同步进缓存。
    final m = _readMeta(key);
    if (m != null) {
      final t = (m['type'] ?? '').toString();
      if (t.isNotEmpty) return t;
    }
    return 'video/mp4';
  }

  /// m3u8 命中：.bin 存的是原始清单，按当前回环端口把分片（或主清单的
  /// 第一条变体）改写成 /vp/ 地址，分片请求才能落到各自的本地缓存。
  /// 端口每次启动可能变化，必须现取现写，不能把代理地址存进缓存。
  static Future<void> _servePlaylist(
    HttpRequest req,
    String key,
    String url,
    Map<String, String> headers,
    Map<String, dynamic> meta,
  ) async {
    // 改写结果按 (key, 端口) 缓存：端口每次启动变化，同一进程内同一清单
    // 只需改写一次。图片序列清单可达上千行，逐行 await playableUrl +
    // 每次读 .bin 都是主 isolate 同步开销（禁用超分仍卡的主因之一）。
    final port = await ensurePort();
    final cacheKeyName = '$key@$port';
    var bytes = _playlistWire[cacheKeyName];
    if (bytes == null) {
      String text;
      try {
        text = _file('$key.bin').readAsStringSync();
      } catch (_) {
        _text(req, 502, 'playlist cache missing');
        return;
      }
      final base = Uri.tryParse(url)?.resolve('.') ?? Uri.parse(url);
      final variant = meta['variant']?.toString();
      final buf = StringBuffer();
      var rewritten = false;
      for (final line in text.split('\n')) {
        final raw = line.trimRight();
        if (raw.isEmpty || raw.startsWith('#')) {
          buf.writeln(raw);
          continue;
        }
        // 主清单只缓存第一条变体，其余原样留给播放器自行回源。
        if (variant != null && rewritten) {
          buf.writeln(raw);
          continue;
        }
        final target = variant ?? base.resolve(raw.trim()).toString();
        buf.writeln(await playableUrl(target, headers));
        rewritten = true;
      }
      bytes = utf8.encode(buf.toString());
      _playlistWire[cacheKeyName] = bytes;
    }
    final res = req.response..statusCode = 200;
    res.headers.set(HttpHeaders.contentTypeHeader, _metaType(key));
    res.headers.set(HttpHeaders.contentLengthHeader, '${bytes.length}');
    if (req.method == 'HEAD') {
      unawaited(res.close());
      return;
    }
    res.add(bytes);
    await res.close();
  }

  /// 命中缓存：标准 Range（含后缀范围）响应 206，非法范围 416。
  static Future<void> _serveFile(
    HttpRequest req,
    File file,
    String contentType,
  ) async {
    final length = file.lengthSync();
    final range = parseByteRange(req.headers.value(HttpHeaders.rangeHeader), length);
    if (range == null && req.headers.value(HttpHeaders.rangeHeader) != null) {
      final res = req.response..statusCode = 416;
      res.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$length');
      unawaited(res.close());
      return;
    }
    final start = range?.start ?? 0;
    final end = range?.end ?? (length - 1);
    final res = req.response..statusCode = range == null ? 200 : 206;
    res.headers.set(HttpHeaders.contentTypeHeader, contentType);
    res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    res.headers.set(HttpHeaders.contentLengthHeader, '${end - start + 1}');
    if (range != null) {
      res.headers.set(
          HttpHeaders.contentRangeHeader, 'bytes $start-$end/$length');
    }
    if (req.method == 'HEAD') {
      unawaited(res.close());
      return;
    }
    await for (final chunk in file.openRead(start, end + 1)) {
      res.add(chunk);
    }
    await res.close();
  }

  /// 未命中：透明回源；顺带把完整 200 落盘，下次切回即命中。
  static Future<void> _passthrough(
    HttpRequest req,
    String url,
    Map<String, String> headers,
    String key,
  ) async {
    final uri = Uri.tryParse(url);
    if (uri == null) {
      _text(req, 400, 'bad upstream url');
      return;
    }
    final client = HttpClient()..idleTimeout = const Duration(seconds: 60);
    try {
      final rq = await client.openUrl('GET', uri)
        ..followRedirects = true
        ..maxRedirects = 5;
      headers.forEach(rq.headers.set);
      final clientRange = req.headers.value(HttpHeaders.rangeHeader);
      if (clientRange != null) {
        rq.headers.set(HttpHeaders.rangeHeader, clientRange);
      }
      final resp = await rq.close().timeout(const Duration(seconds: 30));
      final res = req.response..statusCode = resp.statusCode;
      for (final h in const <String>[
        HttpHeaders.contentTypeHeader,
        HttpHeaders.contentLengthHeader,
        HttpHeaders.contentRangeHeader,
        HttpHeaders.acceptRangesHeader,
      ]) {
        final v = resp.headers.value(h);
        if (v != null) res.headers.set(h, v);
      }
      res.headers.set(HttpHeaders.acceptRangesHeader,
          resp.headers.value(HttpHeaders.acceptRangesHeader) ?? 'bytes');

      // HLS：清单内的分片地址改写成回环代理地址，分片请求才走本地缓存
      if (isPlaylistUrl(url) && resp.statusCode == 200) {
        final text = await utf8.decoder.bind(resp).join();
        final base = uri.resolve('.');
        final buf = StringBuffer();
        for (final line in text.split('\n')) {
          final raw = line.trimRight();
          if (raw.isEmpty || raw.startsWith('#')) {
            buf.writeln(raw);
            continue;
          }
          buf.writeln(await playableUrl(base.resolve(raw).toString(), headers));
        }
        final bytes = utf8.encode(buf.toString());
        res.headers.set(HttpHeaders.contentLengthHeader, '${bytes.length}');
        res.add(bytes);
        await res.close();
        return;
      }

      if (resp.statusCode != 200 || clientRange != null) {
        await resp.pipe(res);
        return;
      }
      // 渐进流：边回源边写缓存（Range 请求不落，避免半文件被当完整缓存）
      final part = _file('$key.part');
      final sink = part.openWrite();
      var total = 0;
      try {
        await for (final chunk in resp) {
          total += chunk.length;
          res.add(chunk);
          if (total <= _perEpisodeBytes) sink.add(chunk);
        }
        await res.close();
        await sink.flush();
        await sink.close();
        if (total <= _perEpisodeBytes) {
          final target = _file('$key.bin');
          if (target.existsSync()) target.deleteSync();
          part.renameSync(target.path);
          _writeMeta(key, <String, dynamic>{
            'done': true,
            'bytes': total,
            'type': resp.headers.value(HttpHeaders.contentTypeHeader) ?? '',
          });
          _cacheBytesLedger = _cacheBytesTracked + total;
          _evictThrottled(protectedKey: key);
        } else if (part.existsSync()) {
          part.deleteSync();
        }
      } catch (_) {
        try {
          await sink.close();
        } catch (_) {}
        if (part.existsSync()) part.deleteSync();
      }
    } catch (e) {
      _text(req, 502, 'video preload failed: $e');
    } finally {
      client.close();
    }
  }

  static void _text(HttpRequest req, int code, String msg) {
    try {
      final res = req.response..statusCode = code;
      res.headers.set(HttpHeaders.contentTypeHeader, 'text/plain; charset=utf-8');
      res.add(utf8.encode(msg));
      unawaited(res.close());
    } catch (_) {}
  }
}

/// m3u8 分片进度：EXTINF 时长决定它在整集中的权重，bytes 为已落盘字节。
class _SegmentInfo {
  final String url;
  final String key;
  final double seconds;
  int bytes;

  _SegmentInfo(this.url, this.key, this.seconds, [this.bytes = 0]);
}

/// 单集下载进度快照（已下字节 / 总字节）。
class _DownloadProgress {
  final int bytes;
  final int total;
  const _DownloadProgress(this.bytes, this.total);
}

/// 解析 HTTP Range（bytes=a-b / bytes=-n / bytes=n-），越界返回 null。
({int start, int end})? parseByteRange(String? raw, int length) {
  if (raw == null || length <= 0) return null;
  final m = RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(raw.trim());
  if (m == null) return null;
  final a = m.group(1) ?? '';
  final b = m.group(2) ?? '';
  if (a.isEmpty && b.isEmpty) return null;
  if (a.isEmpty) {
    final suffix = int.tryParse(b);
    if (suffix == null || suffix <= 0) return null;
    final start = length - suffix > 0 ? length - suffix : 0;
    return (start: start, end: length - 1);
  }
  final start = int.tryParse(a);
  if (start == null || start >= length) return null;
  final parsedEnd = b.isEmpty ? length - 1 : int.tryParse(b);
  if (parsedEnd == null || parsedEnd < start) return null;
  return (start: start, end: parsedEnd < length ? parsedEnd : length - 1);
}
