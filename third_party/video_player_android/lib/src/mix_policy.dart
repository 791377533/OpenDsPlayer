// Copyright 2013 The Flutter Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

/// 按实例混音策略（A2 无缝换集音频焦点修复，fork 专属）。
///
/// 原生 `VideoPlayerOptions.mixWithOthers` 默认 false，与「未指定」无法区分；
/// 因此只有显式请求 true 才下发按实例覆盖，其余情况返回 null，
/// 让原生沿用全局 `setMixWithOthers` 的既有语义，避免误伤普通实例。
///
/// 无缝预热实例显式传 true：预热阶段的 `play()` 只用于等首帧，
/// 不应该申请音频焦点打断当前集播放（表现为换集后 5/8 秒自动暂停）。
bool? resolvePerInstanceMixWithOthers(bool? requested) {
  return requested == true ? true : null;
}
