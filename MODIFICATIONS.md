# OpenDsPlayer 追更收藏与底栏改造说明（2026-12-01）

## 项目来源

- 源码：`hjdhnx/OpenDsPlayer` master（Flutter / Dart，版本 1.0.2+100）。
- 解压位置：`OpenDsPlayer-src/OpenDsPlayer-master`。
- 手机包名按 2026-12-01 用户要求改为 `com.dsplayer.ds_playes`（与原版
  `com.dsplayer.ds_player` 并存安装，旧数据不迁移）；namespace 与 Kotlin
  包目录保持 `com.dsplayer.ds_player` 不变。Windows 仍为 `ds_player.exe`。

## 需求与实现

### 1. 主界面「我的」左边加收藏按钮

- `lib/pages/shell/shell_page.dart`：
  - `pageSlotIds` / `bottomNavIds` 在 `nav.profile` 前插入 `nav.favorite`；
  - `_pages` 插入 `const FavoritePage()`，位置与 `pageSlotIds` 对齐；
  - 新增 `favoriteTabIndex`，补 `_railTabTarget` / `_destinationFor` /
    溢出菜单图标与文案；`nav.favorite` 因此成为常驻 tab（不是路由页），
    宽屏 Rail 与手机底栏同一套 id 语义。

### 2. 追更收藏：打开即检测 + 置顶 + 换色

- 新增 `lib/services/follow_update_service.dart`（在 `main.dart` 注册）：
  - `FollowInfo`：`playable`（当前源可播最大集号）、`watched`（看到的最大集号）、
    `newCount = playable - watched`、`hasUpdate = newCount > 0`。
  - 检测按收藏条目走 `T4Client(site).detail(vodId)`，三路并发、单条 15 秒超时，
    结果写回收藏条目 `followInfo` 字段（跟随原有 Hive 备份/导出，不新增 box）。
- `lib/pages/favorite/favorite_page.dart`：
  - `initState` 下一帧即 `checkAll()`；`didChangeAppLifecycleState(resumed)` 再查；
    作为常驻 tab 时订阅 `ShellController.index`，每次切回收藏页再查。
  - 有更新项排最前，其次按待看集数降序，最后按收藏时间。
  - 有更新卡片用主色容器底 + 2dp 主色描边；无更新卡片保持原样。
  - 角标按 2026-12-01 实截二次修正：「新 N 集」只在有更新时显示，放卡片
    **右上角**，蓝字（`0xFF1677FF`）白底；「当前源可播至 N 集 / 看到第 N 集」
    移到卡片**图片下方右侧**的独立一行（竖排右对齐，窄卡片不省略），
    不再叠在图片上遮挡原卡文字。「看到第 0 集」也会显示。
  - 网格卡片内部图片用 `Expanded` 占满单元，外层装饰 Column 必须用
    `mainAxisSize.max + Expanded(card)`；曾误用 `min` 使图片塌成 0 高，
    只剩「新 N 集」角标（实截问题根因，已修复）。
- 标题栏右侧加红色「点击更新」按钮，强制重跑一轮（检测中显示「检测中」）。

### 3. 多线路/多历史取数字最大

- `FollowUpdateService.maxPlayable()` 遍历 `T4Vod.lines` 所有线路，逐集解析数字集号，
  取**所有线路中的最大值**（不是首选线路，也不是集数最多的线路）；
  详情无数字集号时回退 `vod_remarks` 的「更新至 N 集 / 全 N 集」。
- `watchedEpisodeFor()` 按「收藏 box key / `siteKey + 列表vodId` /
  `siteKey + 详情回显vodId` / 同站片名」多口径回查观看历史，取
  `episodeIndex + 1` 的最大值，多条线路/多个源的进度合并为「看到最多那集」。
  部分源详情回显 id 与列表 id 不同，只按 `vodId` 匹配会恒为 0（截图问题根因）。

### 4. 本地源管理改为手动排序

- `lib/services/site/site_service.dart` 新增 `reorderPyLocalSites(oldIndex, newIndex)`：
  只调整 `sites` 里 `py-local` 段的相对位置，其他源不动；
  复用既有 `_persistSites()` 写回 `GStorage.site['sites']`，重启/扫描后保持。
- `lib/pages/plugins/py_sources_page.dart`：「本地源」Tab 的 `ListView.builder`
  换成 `ReorderableListView.builder`，长按卡片或拖右侧 `drag_handle` 排序；
  搜索态禁拖（索引对应全量表会错序）。设置-源管理页对本地源 `return 0`，
  顺序自动跟随新表。

### 5. Windows 包同步追更收藏 + 修复搜索历史点击

- 追更收藏本身是跨端共享代码：`FavoritePage` 与 `FollowUpdateService`
  同在壳层 `pageSlotIds/_pages` 中，`main.dart` 全局注册，Windows 编译产物
  自动包含。把桌面 Rail 的「收藏」移到「我的」左边，与手机底栏一致。
- 修复 Windows 搜索历史/热搜胶囊点击无反应：`TagChipFlow` 在
  `dsFocus=true` 时原来只包 `DsFocusable`（仅键盘 OK 激活），鼠标点击没有
  回调；现在内层加 `InkWell.onTap`，键盘 `onActivate` 与鼠标点击都触发搜索。
- 构建环境问题处理：
  - 下载 `nuget.exe` 到 `win-tools/`，写入 CMake 缓存 `NUGET` 路径；
  - media_kit 的 `mpv-dev-x86_64-20260607-git-43b14a4.7z` 原文件 0 字节，
    通过 ghproxy 镜像断点续传补齐，MD5 与插件要求一致；
  - MSVC 14.51 弃用 `<experimental/coroutine>`，给 ephemeral 的
    inappwebview CMakeLists 补 `_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS`。

### 6. 只打 64 位 APK

- `android/app/build.gradle.kts` 的 `defaultConfig` 加
  `ndk { abiFilters.add("arm64-v8a") }`；配合构建参数
  `flutter build apk --release --target-platform android-arm64`。
- 实测 `abiFilters` 未能拦住依赖 AAR 内的 `librtmp-jni.so`（来自
  `io.antmedia:rtmp-client`）与 `plugin_mpv` 的 `libmediakitandroidhelper.so`
  的 x86_64 副本，故在 `packaging.jniLibs.excludes` 额外按目录整段排除
  `armeabi-v7a / x86 / x86_64 / mips / mips64`。最终 APK 仅含
  `lib/arm64-v8a/`（4 个 so）。

### 7. 播放控制层加「片头 / 片尾」快捷记忆（Win + 手机同步）

- 在统一底栏 `KernelBottomBar` 中新增两个文字按钮，**紧跟「下一集」**
  （用户实截二次修正：原先放在「选集」前不符合预期）；内嵌预览、全屏页、
  Exo / IJK / MPV 三内核均可见（`KernelViewConfig → 视频视图 →
  KernelFullscreenPage → KernelControlLayer → KernelBottomBar` 全链路透传）。
- 点「片头」：按 `kernel.position` 当前秒数记为片头结束点并写本片历史；
  按钮文案立即变成记住的 mm:ss，再点一次按新位置覆盖更新；**长按**该时间
  清除标记，按钮恢复「片头」。仍在片头区间内会立即跳到新记位点。
- 点「片尾」：按 `总时长 − 当前秒数` 记为片尾提前量并写本片历史；
  按钮文案立即变成记住的 mm:ss，再点覆盖更新；**长按**清除标记恢复「片尾」
  （与既有 `tailSkip` 自动续播语义一致）。
- 宿主收口在 `DetailController.markSkip(head, seconds)`，toast 反馈已记秒数；
  原有「更多 → 跳过片头/片尾」滑条对话框保留。

### 8. 播放方向恒按集号由小到大（正/倒序只影响列表显示）

- 问题实截：选集面板点成**倒序**后，播完第 9 集自动连播到第 8 集，
  按「下一集」按钮同样倒着走。
- 根因：`DetailController.playSequence()` 原先在 `orderReversed=true` 时
  把整条播放序列 `seq.reversed`，而自动连播 `_onEpisodeEnd`、按钮
  `playNext()/playPrev()`、列表循环、`_prefetchNext()` 预取下一集、
  上下滑切集全部经由 `_seqNeighbor(±1)` 读这条序列，于是「下一位」变成集号 −1。
- 改法：`playSequence()` 恒返回原始索引 `0..n-1`，`orderReversed` 只留给
  `EpisodeGrid/EpisodeBoard` 翻选集列表排版，不再参与任何播放决策。
  一处改动覆盖自动连播、下一集/上一集、列表循环从头（第 1 集）、
  预取下一集、上下滑切集全部链路。
- 配套收口：
  - `playPrev()` 的跨线路回退去掉 `!orderReversed.value` 门槛（播放恒正序，
    第 1 集再往前回到上一条线路末集），边界 toast 固定「已经是第一集了」；
  - `playNext()` 边界 toast 固定「已经是最后一集了」；
  - `toggleOrder()` 提示改为「已切为倒序显示（播放仍按正序）/ 已切为正序显示」，
    选集面板 tooltip 改为「切为倒序显示 / 切回正序显示」；
  - 同步修正 `detail_controller.dart`、`episode_panel.dart` 中描述「倒序翻播放
    序列」的过时注释。
- 选集面板的倒序显示能力保留，用户仍可倒着浏览剧集列表。

### 9. WebDAV 收藏同步（手机 ↔ 电脑）

- 收藏页标题栏「点击更新」右侧新增云形同步按钮：未配置时点击弹出设置框，
  已配置时点击直接双向同步；长按随时改设置，设置框内可「清除配置」。
- 配置项经 `SettingBoxKey` / `Pref` 持久化：服务器根地址、账号、密码 /
  应用专用密码、远端文件名（默认 `dsplayer/favorites.json`）、
  「打开收藏时自动同步」开关（默认关，开启后进入/切回收藏页静默同步一次）。
  **手机和电脑填同一份配置即可互通**。
- 新增 `lib/services/webdav_sync_service.dart`（`main.dart` 全局注册）：
  复用项目既有 `dio ^5.9.1`，走 WebDAV `GET / PUT / MKCOL` + Basic Auth；
  401/403 提示账号密码错误，GET 404 视为远端首次创建，PUT 409 自动逐级
  `MKCOL` 建父目录后重试。Android 侧已有 INTERNET 权限与
  `usesCleartextTraffic=true`，http/https 地址都可用。
- 远端文件是快照 JSON（v2）：
  `{"version":2,"updatedAt":...,"favorites":{...},"histories":{...}}`；
  `favorites` 与 `FavoriteService.exportJson()` 兼容，`histories` 与
  `HistoryService.exportJson()` 兼容。旧版 v1 文件（只有 favorites）仍可读，
  历史部分按「首次/并集」处理，不会被误删。
- **三路合并**：base = 上次同步成功后的完整快照（`webdavBaseSnapshot`）、
  local = 本机收藏、remote = 远端快照。新增与修改按条目 `time` 取较新者；
  删除以 base 为基准双向传播（某端删后又有新改动则保守保留，避免误删）；
  首次同步无 base 时按并集处理，不会误删任何一端已有收藏。
  `FavoriteService.replaceAll()` 整份覆盖本地并重拍 L1 备份，防崩溃恢复
  把同步前的旧快照复活。观看记录同样走三路合并（见第 10 节），由
  `HistoryService.replaceAll()` 覆盖并按 500 条上限裁剪后写回远端。
  同步成功后自动重跑一轮追更检测，toast 同时显示观看记录条数与
  「同步进度/片头」条数。

### 10. 修复「看到哪一集 / 片头」未随 WebDAV 同步

- 反馈：手机 ↔ 电脑同步后，收藏条目过来了，但「看到第 N 集」和播放器里
  记住的「片头/片尾」时间没有跟过去。
- 根因：「看到哪一集」由 `FollowUpdateService.watchedEpisodeFor()` 从
  `HistoryService.histories` 读取（`episodeIndex + 1` 最大值），片头/片尾
  记忆也存在同一条历史记录的 `headSkip` / `tailSkip` 字段里——
  **两类数据都在播放历史，而第 9 节的同步只搬了 `favorites`**。
- 改动：
  - `lib/services/webdav_sync_service.dart`：远端快照升级 v2，新增
    `histories` 段；本地 / 远端 / base 三路各自合并 favorites 与 histories；
    v1 旧文件或本机旧水位缺 `histories` 段时，历史一律按并集合并，绝不误删。
    同步 toast 增加「观看记录 N 条 / 同步进度·片头 N 条」。
  - `lib/services/history_service.dart`：新增 `replaceAll()`（整份覆盖 +
    500 条上限裁剪，返回值同时用于回写远端与记录水位，避免两端条数抖动）；
    `record()` 增加 `headSkipAt` / `tailSkipAt` 标记时间戳。
  - `lib/pages/detail/detail_controller.dart`：`markSkip()` 与
    「更多 → 跳过片头/片尾」写入标记时间戳，恢复历史时读回；
    `_record()` 透传两个时间戳。
- **历史条目字段级合并**（`_mergeHistoryEntry`）：在「按 time 取新」基础上，
  1. `episodeIndex` 取两端最大值，并把该条的 `lineIndex / position /
     duration` 一并带过来，避免另一端较旧记录把「看到哪一集」回退或错位；
  2. `headSkip` / `tailSkip` 按 `headSkipAt` / `tailSkipAt`（最后一次显式
     标记）取较新者，**清除标记（长按归零）也能跨端传播**；升级前的旧
     记录没有时间戳时退化为「保留非零记忆」，不让另一台没标记的设备
     把片头抹掉。
- 同步完成后收藏页强制重跑追更检测，「看到第 N 集」立即刷新；播放历史
  `histories` 是 RxMap，`replaceAll()` 触发 UI 刷新。注意：设置里的
  **全局**「跳过片头/片尾默认秒数」仍是本机设置，不参与同步；同步的是
  每部剧单独记住的片头/片尾时间。

## 构建与验证

- 本机原无 Flutter SDK，安装 Flutter 3.47.2（Dart 3.13.2）到 `F:/flutter`；
  引擎/Dart/Gradle 依赖走腾讯云镜像（`FLUTTER_STORAGE_BASE_URL`、
  Gradle wrapper distributionUrl），首次 `flutter pub get` 后恢复原始 `pubspec.lock`
  以避免依赖漂移。
- 构建环境临时调整（未写入交付源码的语义）：`android/gradle.properties` 降为
  `-Xmx2G` + `workers.max=2` + 非 daemon（本机 15GB 内存，4G heap 时 JVM 崩溃）；
  `org.gradle.offline=false`（首次需联网补依赖）。
- `flutter analyze` 无 error（最后一次为 `No issues found!`）；
  `flutter build apk --release --target-platform android-arm64` 构建成功。
  先做了一次 `flutter clean && flutter pub get && flutter build apk ...`
  全量重建，确认非 arm64 so 并非旧产物残留；随后补上 jniLibs 目录排除并增量
  重打，最终 `unzip -l` 只列 4 个 `lib/arm64-v8a/*.so`，`unzip -t` 无损坏。
  2026-12-01 角标/片头片尾/包名改动后串行重编，`aapt dump badging` 确认
  `com.dsplayer.ds_playes / 1.0.2 (100)`，ABI 与完整性复核不变，最终包约 19.5MB。
- Windows：`flutter build windows --release --no-pub` 成功，产出
  `ds_player.exe 1.0.2+100`（Dart AOT `data/app.so` 已同步更新）；
  Release 安装目录复制到 zip，`unzip -t` 通过，内含 `ds_player.exe`、
  `flutter_windows.dll`、`data/app.so`（23MB）与全部插件 DLL。
  zip SHA256 `d2373b9aad781086f9d81c80618fb6644d2d89d05362395cf2d31e4323be5ad8`
  （2026-12-02 重打包后的最新值）。
  注意：两端必须串行构建，曾并行触发 Windows 端 MSVC `Out of memory`。
- 2026-12-01 后续「播放方向恒按集号递增」「WebDAV 收藏同步」两轮改动，
  均先 `flutter analyze`（No issues found!）再串行重编两端：Android 复核
  `aapt dump badging` = `com.dsplayer.ds_playes / 1.0.2 (100)`、仅 4 个
  `lib/arm64-v8a/*.so`、`unzip -t` 通过；Windows 重编并重新压缩，
  Dart AOT `data\app.so` 时间戳同步更新（21:21），zip `unzip -t` 通过，
  SHA256 见上。

## 交付物

- `OpenDsPlayer-追更收藏-arm64-release.apk`（包名 `com.dsplayer.ds_playes`，
  仅 arm64-v8a，约 20MB）。
- `OpenDsPlayer-追更收藏-win-x64-1.0.2.zip`（Windows 免安装版，约 38MB，
  解压后运行 `ds_player.exe`）。本机未装 Inno Setup，未提供 setup.exe。

## 限制与注意

1. release 使用项目自带的 debug keystore 签名；因包名已改为
   `com.dsplayer.ds_playes`，会与原版 `com.dsplayer.ds_player` **并存安装**，
   旧版收藏/历史数据不迁移。插件 Python 服务的可信包名白名单已同步加入新包名，
   但已预编译的插件 APK 如需放行新包名需重新编译插件。
2. 追更检测依赖源详情接口：慢源单条 15 秒超时，失败时保留上次结果；
   某次检测拿不到集号时显示兜底备注数字或旧值，不会误报「新集」。
3. Android 未真机实测；Windows 只做编译与包完整性校验，未做 GUI 冒烟。
   建议安装后重点确认：底栏/Rail「我的」左侧有收藏 tab、打开收藏自动检测、
   「点击更新」有反馈、有更新项置顶并变色、新集角标在右上且蓝字白底、
   可播至/看到在图片下方右侧、多线路时显示最大集号、
   本地源长按可拖排序、Windows 搜索历史/热搜词点击可跳转搜索、
   控制栏「片头/片尾」紧跟下一集、点一次记录显示时间、再点覆盖、长按清除、
   选集列表切倒序后自动连播与「下一集」仍按集号递增（不倒着播）、
   收藏页云形按钮可配置并触发 WebDAV 同步。
4. WebDAV 同步是整份快照合并，未做 ETag 乐观锁：尽量避免两端**同时**点同步
   （后写会覆盖先写）。首次同步按并集处理；若某端清过配置或从未同步，
   首次可能把另一端已删但本端仍存的收藏拉回，之后即按正常删除传播。
   密码以明文存在本机设置盒，建议使用 WebDAV 应用专用密码，并优先用 https。
   观看记录按条目 time 取新，两端设备时钟相差过大时以时钟较新一端为准；
   「看到哪一集」取两端最大集号（不会因另一端回看旧集而倒退）。


## 2026-12-02 重打包（WebDAV v2：观看记录 / 片头片尾同步）

- 反馈「看到哪一集、片头、片尾没同步上」的根因确认：这三类数据都存在
  播放历史 `histories`，而上一轮 WebDAV 只搬了 `favorites`；且当时交付的
  APK/zip 是 12-01 21:18~21:22 的旧包，**尚未包含 v2 代码**，所以用户
  实测到的仍是旧行为。本轮把 v2 改动真正编入两端产物。
- 构建环境修复记录（本机特有，非源码改动）：一次版本号查询把
  `F:/flutter/bin/cache` 的 Dart SDK 目录重命名，已用 `dart-sdk.old1`
  还原并写回 `engine.stamp = a804b261…`；随后 Gradle 出现多个 lock 文件
  「拒绝访问」，经对照实验确认是旧 `gradle-home` 目录的瞬时状态，用原生
  Gradle `help --offline --no-daemon` 复验通过后恢复，继续沿用原
  `GRADLE_USER_HOME` 构建（换全新目录反而会因复制过来的 Kotlin DSL 脚本
  缓存导致 `settings.gradle.kts` 编译 unresolved，已弃用）。
- 两端串行重编，均 `flutter analyze` → `No issues found!`：
  - Android：`flutter build apk --release --target-platform android-arm64`，
    `√ Built`（19.5MB，250.4s）。`aapt dump badging` =
    `com.dsplayer.ds_playes / 1.0.2 (100)`；`unzip -l` 仅 `lib/arm64-v8a/`
    且 4 个 `.so`；`unzip -t` 无损坏。
  - Windows：`flutter build windows --release --no-pub`，`√ Built
    ds_player.exe`（154.6s）。Dart AOT `data\app.so` 更新为 23790472 字节、
    SHA256 `7b1c674c3564a8d244d3a7b55c2e45d7067d79fe01be6d021783bcf72a139da2`；
    按安装目录全量重压 zip（169 条目，`unzip -t` 通过，约 38MB），
    zip SHA256 `d2373b9aad781086f9d81c80618fb6644d2d89d05362395cf2d31e4323be5ad8`。
- 升级注意：两端都要换成新包再同步。旧版 v1 远端快照仍可读，首次同步
  按并集处理；同步水位 `webdavBaseSnapshot` 会自动升级为含 `histories`
  的 v2 结构。全局「默认跳过片头/片尾秒数」是本机设置，不参与同步。
