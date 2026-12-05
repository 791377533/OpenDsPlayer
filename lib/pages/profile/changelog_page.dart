import 'package:ds_player/common/widgets/states.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/utils/app_background.dart';
import 'package:material_ui/material_ui.dart';

/// 更新日志阅读页入口保留，但按用户要求清空软件内展示：
/// 不再枚举/渲染任何版本档案，点进去始终显示「暂无版本档案」。
/// 仓库 docs/changelog/ 文档档案本身保留（发版流程仍需），仅本页不再读取。
class ChangelogPage extends StatefulWidget {
  const ChangelogPage({super.key});

  @override
  State<ChangelogPage> createState() => _ChangelogPageState();
}

class _ChangelogPageState extends State<ChangelogPage> {
  @override
  void initState() {
    super.initState();
    UiActions.bindScope('changelog', const {});
  }

  @override
  void dispose() {
    UiActions.unbindOwner('changelog');
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: const Text('更新日志'),
      ),
      body: ColoredBox(
        color: AppBackground.glassSurface(cs.brightness) ??
            cs.surfaceContainerLow,
        child: const EmptyState('暂无版本档案'),
      ),
    );
  }
}
