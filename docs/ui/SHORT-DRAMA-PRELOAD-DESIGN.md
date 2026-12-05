# 短剧预载（播放字节缓存）

> 状态：部分实施（CI analyze/test/APK 冒烟待验，真机切集命中与流量口径待人工验收） ｜ 最后更新：2026-12-04 ｜ 关联代码：lib/services/media/video_preload_service.dart

## 一、目标与边界

对齐短剧产品的「短剧预载」体验：本集开播后，后台依次解析并预载**播放序列中后面所有时长在档位内的集**的视频字节，切集时不再等网络缓冲。与既有「预加载下一集」（`Pref.preloadNextEpisode`，只提前解析直链）是两层能力，互不替代：先预解析拿到直链，再预载字节。

三项设置落在「设置 → 播放器 → 短剧预载」：

| 项 | 键 | 默认 | 语义 |
|---|---|---|---|
| 短剧预载 | `shortDramaPreload` | 开 | 总开关；关则不预拉字节（既有预解析不受影响） |
| 预载时长上限 | `shortDramaPreloadMinutes` | 15 分钟 | 逐集判定：m3u8 按 EXTINF 求和，渐进流按 HEAD Content-Length 与 `分钟 × 4MB` 预算比较，超档位跳过该集 |
| 清理短剧预载缓存 | — | — | 删除 `<tmp>/video_preload` 下 .bin/.json/.part，行尾显示占用大小 |

不碰手动下载与播放器内核缓存；不新增 pub 依赖；不修改播放内核与 `DetailController` 门面签名。

## 二、实现结构

`VideoPreloadService`（`lib/services/media/`，L3 领域服务）：

1. **缓存键**：`sha1(url + 归一化请求头)`（头名小写排序）。防盗链头不同的同一 URL 视为不同资源，避免串号 403。
2. **预载**：`DetailController._prefetchNext()` 串行遍历后续集，逐集解析后 **await** `warm()` 落盘（同一时刻只下载一集，每集之间让出 3 秒带宽），避免与当前集播放抢连接导致正片缓冲；渐进流先用 HEAD Content-Length 过滤再整文件流式落盘，m3u8 按 EXTINF 判定后逐分片落盘。单集字节预算 `分钟 × 4MB`（约 0.5 Mbps），超限丢弃半成品。当前正片本身不走预载，仍按源站边播边拉。
3. **播放**：`playableUrl()` 懒起 127.0.0.1 回环 `HttpServer`，源 URL 与请求头编码进 query；`DetailController` 在直链分支命中缓存时把播放地址换成代理地址，请求头清空由代理注入，原始地址留 `rawUrl/rawHeaders` 供直连自愈。
4. **命中**：完整缓存按标准 Range（含后缀范围）回 206，非法范围回 416；未命中透明回源并顺带落盘。m3u8 清单里每个分片地址改写成回环代理地址，分片请求同样走缓存。
5. **清理/淘汰**：`cacheSizeBytes()` / `clearCache()` 供设置页展示；总量预算 = 单集预算 × 剩余集数（钳到 2GB 上限），超预算按最旧优先淘汰。

## 三、已知限制

- 渐进流无法在起播前拿到某集时长，用 HEAD Content-Length 与字节预算近似过滤；m3u8 可由清单精确判定。HEAD 不支持时放行，由 `warm()` 下载阶段兜底丢弃。
- 在飞下载无法被 `clearCache()` 中断，清理后仍可能有少量字节落盘（下一次清理即净）。
- 回环代理仅在应用进程内有效；投屏消费的是解析产物原始地址，不经本机缓存。
- 预载发生在解析成功之后；嗅探型/阅读型产物不缓存。

## 四、验证

- 纯逻辑契约：`test/video_preload_test.dart`（缓存键、档位、清单时长、Range 解析）。
- CI：`.github/workflows/ci.yml` 在 PR 上跑 `flutter analyze --no-pub` + 全量测试 + Android 编译冒烟。
- 真机待验：短剧连续切集命中缓存、m3u8 分片改写、清缓存占用归零、防盗链头透传。
