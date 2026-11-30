import 'package:ds_player/pages/child_lock/child_lock_controller.dart';
import 'package:ds_player/pages/child_lock/widgets/seven_segment_lock.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 「关闭童锁」验证弹窗（docs/ui/CHILD-LOCK-DESIGN.md §5）：
/// 关锁同样要过一次七段验证，防孩子进软件后自己把锁关掉——与启动锁页
/// 共用 [SevenSegmentLock]（组件复用闭环，§6）。
///
/// 与启动页的差异：**错误不退出应用**（此处是本人已在软件内的正常操作，
/// 失败给重试并把目标数字换一个），验证通过返回 true。
Future<bool> showChildLockVerifyDialog(BuildContext context) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (_) => const ChildLockVerifyDialog(),
  );
  return ok ?? false;
}

class ChildLockVerifyDialog extends StatefulWidget {
  const ChildLockVerifyDialog({super.key});

  @override
  State<ChildLockVerifyDialog> createState() => _ChildLockVerifyDialogState();
}

class _ChildLockVerifyDialogState extends State<ChildLockVerifyDialog> {
  ChildLockController _c = ChildLockController();
  bool _wrong = false;

  /// 取消钮跳过焦点遍历（DBBOX5C 用户实测拍板）：D-pad 从段区下移的
  /// 几何最近项是「取消」，焦点默认落取消导致 OK 误触、永远拼不了数。
  /// 跳过后遍历直达「确认关闭」；取消走系统 BACK（弹窗默认 pop）或触摸
  late final _cancelNode =
      FocusNode(canRequestFocus: false, skipTraversal: true);

  @override
  void initState() {
    super.initState();
    // 七段/确认语义 id（禁坐标铁律）；owner 独立于启动锁页的 'childlock'
    UiActions.bindScope('childlockverify', {
      for (final seg in kSegmentNames)
        'childlockverify.seg.$seg': () => _toggleSeg(seg),
      'childlockverify.confirm': _confirm,
      'childlockverify.clear': () => setState(_c.clear),
    });
  }

  @override
  void dispose() {
    _cancelNode.dispose();
    UiActions.unbindOwner('childlockverify');
    super.dispose();
  }

  void _toggleSeg(String seg) {
    setState(() {
      _c.toggle(seg);
      _wrong = false;
    });
  }

  void _confirm() {
    if (_c.verify()) {
      Get.back<bool>(result: true);
    } else {
      // 弹窗内失败不退出应用，换一道题重试
      setState(() {
        _wrong = true;
        _c = ChildLockController();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('关闭童锁'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '请点亮 LED 拼出下方数字，确认是本人操作。',
              style: TextStyle(fontSize: 13, color: AppColors.text2),
            ),
            const SizedBox(height: 10),
            Text(
              '${_c.target}',
              style: TextStyle(
                fontSize: 40,
                fontWeight: FontWeight.w700,
                height: 1,
                color: AppColors.primary,
              ),
            ),
            const SizedBox(height: 10),
            SevenSegmentLock(
              lit: _c.lit,
              height: 140,
              glow: false,
              accent: AppColors.primary,
              onToggle: _toggleSeg,
              // 焦点陷阱（TV 六问题 #5 showDialog 缺口）：弹窗打开焦点自动
              // 落顶段——showDialog 无 FocusScope 陷阱，不抢焦则焦点留在被
              // 遮页面、遥控完全无法拼数（DBBOX5C 实锤）
              autofocusSegment: 'a',
            ),
            if (_wrong) ...[
              const SizedBox(height: 8),
              Text(
                '拼错了，请重试',
                style: TextStyle(fontSize: 12, color: AppColors.danger),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          // 不 autofocus（与段区 autofocusSegment 竞争会抢走焦点，用户实测
          // 每次误落取消）+ 跳过遍历（D-pad 从段区下移直达「确认关闭」）；
          // 取消走系统 BACK 或触摸
          focusNode: _cancelNode,
          onPressed: () => Get.back<bool>(result: false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _confirm,
          child: const Text('确认关闭'),
        ),
      ],
    );
  }
}
