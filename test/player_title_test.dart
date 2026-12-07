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

    test('带总集数时拼「第N集/全N集」', () {
      expect(formatPlayerTitle('沉默的真相', 3, totalEpisodes: 12),
          '沉默的真相 · 第4集/全12集');
      // 总数缺失/非法时退化为原口径，避免「/全0集」
      expect(formatPlayerTitle('沉默的真相', 3, totalEpisodes: 0),
          '沉默的真相 · 第4集');
      expect(formatPlayerTitle('沉默的真相', 3, totalEpisodes: null),
          '沉默的真相 · 第4集');
    });

    test('未选集只显示剧名', () {
      expect(formatPlayerTitle('沉默的真相', -1), '沉默的真相');
    });

    test('多季资源按当前播放线路的季名改写前缀', () {
      const name = '西游问道第九季';
      expect(
        formatPlayerTitle(name, 56, lineName: '第十一季 超清'),
        '西游问道第十一季 · 第57集',
      );
      expect(
        formatPlayerTitle(name, 56, lineName: '第一季 超清'),
        '西游问道第一季 · 第57集',
      );
      // 线路名没有季标记（如画质/全季连播）时不能瞎改源剧名。
      expect(
        formatPlayerTitle(name, 56, lineName: '全季连播 2596集'),
        '西游问道第九季 · 第57集',
      );
      expect(
        formatPlayerTitle(name, 56, lineName: '高清'),
        '西游问道第九季 · 第57集',
      );
    });

    test('线路季名兼容阿拉伯数字、省略「第」与 HTML 高亮', () {
      expect(
        formatPlayerTitle('西游问道', 0, lineName: '第11季'),
        '西游问道第11季 · 第1集',
      );
      expect(
        formatPlayerTitle('西游问道第九季', 0, lineName: '<em>十一季</em> 超清'),
        '西游问道第十一季 · 第1集',
      );
    });
  });
}
