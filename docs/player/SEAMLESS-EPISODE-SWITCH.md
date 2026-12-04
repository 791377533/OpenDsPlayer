# SEAMLESS-EPISODE-SWITCH — 切集无缝过渡、连播提示与控制层集数标题

> 状态：已实施 ｜ 最后更新：2026-12-04 ｜ 关联代码：lib/plugin/player_kernel/、lib/pages/detail/

## 一、问题（用户实测）

自动连播切下一集时有 0.x 秒黑屏；同时弹出「已自动连播下一集」toast 打断沉浸；
控制层顶栏只显示剧名，看不出当前播到第几集。

## 二、黑屏根因与方案

Exo 内核 `setDataSource` 的旧实现是「摘监听 → pause → dispose 旧 controller →
initialize 新 controller」。销毁后 `exo_video_view` 的 `vc==null` 分支渲染空占位，
底下 `Scaffold(backgroundColor: Colors.black)` 就是那段黑屏；视频字节预载只省网络
等待，省不掉 controller 重建。IJK/MPV 复用 texture 天然保留末帧，故只 Exo 中招。

方案：Exo 换源时旧 controller **摘监听 + 暂停但不销毁**，冻结为上一帧画面；
视图在新源首帧就绪前继续画旧 controller 的末帧，首帧到达（或 1.5s 兜底超时）
后换绑新 controller 并延迟 80ms 回收旧 native player（避免下一帧拿已释放 id
抛 `Bad state: No active player with ID N`）。首帧信号复用基类 `notifyFirstFrame`。

改动点：
- `lib/plugin/player_kernel/exo_kernel.dart`：`_frozenVc` / `frameReady` /
  `_frameHandoffTimer` / `_handoffFrame`，`setDataSource` 与 `_disposeController`。
- `lib/plugin/player_kernel/exo_video_view.dart`：Obx 在首帧就绪前渲染
  `frozenVideoPlayerController`。
- 内核插件原生层零改动；iOS/桌面内核不受影响。

已知边界：视觉无缝（画面不黑），音频在换源窗口仍可能有极小空档；新源首帧
在 1.5s 内没出来会强制换帧回落到原有 loading 表现。

## 三、连播提示与标题

- `detail_controller.dart` 的 `_onEpisodeEnd()` 去掉自动连播 toast；切集画面本身
  即是反馈，其他模式（单集循环 / 列表循环 / 播放完毕）提示保持。
- 控制层标题改为 getter 化：`KernelViewConfig.title` 从 `String` 变成
  `String Function()`，顶栏在已有 Obx 内调用闭包（同 `qualityIndex`/`repeatLabel`
  模式），因此**内嵌、全屏路由、画中画**三处切集都能实时更新为
  「剧名 · 第N集」。N 为选集序号（从 1 起），与源侧集名写法无关。
- 纯函数 `formatPlayerTitle`（`lib/utils/vod_name_text.dart`）负责剥 HTML + 拼集数，
  单测见 `test/player_title_test.dart`。
