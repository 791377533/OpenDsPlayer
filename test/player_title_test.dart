// 播放器控制层标题契约：剧名（剥 HTML）· 第N集（选集序号，从 1 起）。
// 纯逻辑测试，不依赖播放器/平台通道。
import 'package:ds_player/utils/vod_name_text.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('formatPlayerTitle', () {
    test('普通剧名 + 选集序号', () {
      expect(formatPlayerTitle('沉默的真相', 0), '沉默的真相 · 第1集');
      expect(formatPlayerTitle('沉默的真相', 11), '沉默的真相 · 第12集');
    });

    test('源侧带高亮 HTML 时剥标签再拼集数', () {
      expect(formatPlayerTitle('<em>沉默</em>的真相', 2),
          '沉默的真相 · 第3集');
      expect(formatPlayerTitle('剧名&nbsp;续集', 0), '剧名 续集 · 第1集');
    });

    test('未选集只显示剧名', () {
      expect(formatPlayerTitle('沉默的真相', -1), '沉默的真相');
    });
  });
}
