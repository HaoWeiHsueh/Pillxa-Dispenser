import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../theme/app_page.dart';
import 'profile_avatar.dart';
import 'app_menu.dart';

/// 侧栏只把选择事件传给父组件，不直接拥有或修改任务。
/// 与 PyQt 信号/槽相似：onSelect 是回调；实际状态更新发生在调用者。
class WorkspaceSidebar extends StatelessWidget {
  const WorkspaceSidebar({
    super.key,
    required this.selected,
    required this.onSelect,
    required this.compact,
    this.expansion = 1,
    required this.onToggle,
    required this.onSignOut,
    this.onExit,
    this.displayName = '管理员',
    this.roleLabel = '管理员',
  });
  final int selected;
  final ValueChanged<int> onSelect;
  final bool compact;
  final double expansion;
  static const double railWidth = 76;
  static const double fullWidth = 232;
  final VoidCallback onToggle;
  final VoidCallback? onSignOut;
  final VoidCallback? onExit;
  final String displayName;
  final String roleLabel;

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('workspace-sidebar'),
    width: railWidth + (fullWidth - railWidth) * expansion,
    decoration: BoxDecoration(
      color: selected == 2 ? AppPage.navigationBackground : Colors.white,
      border: const Border(right: BorderSide(color: Color(0xffe5e5e5))),
    ),
    child: LayoutBuilder(
      builder: (context, bounds) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: bounds.maxHeight),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                children: [
                  Padding(
                    padding: EdgeInsets.symmetric(
                      vertical: 24,
                      horizontal: 13 + expansion,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        if (expansion > 0)
                          Expanded(
                            child: Opacity(
                              opacity: expansion,
                              child: const Padding(
                                padding: EdgeInsets.only(left: 10),
                                child: Text(
                                  'Pillxa',
                                  maxLines: 1,
                                  softWrap: false,
                                  overflow: TextOverflow.clip,
                                  style: TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -.8,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        IconButton(
                          key: const ValueKey('toggle-sidebar'),
                          tooltip: compact ? '展开侧栏' : '收起侧栏',
                          constraints: const BoxConstraints.tightFor(
                            width: 48,
                            height: 48,
                          ),
                          onPressed: onToggle,
                          icon: Transform.rotate(
                            angle: math.pi * (1 - expansion),
                            child: const Icon(
                              Icons.chevron_left_rounded,
                              size: 21,
                              color: const Color(0xff777777),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 48),
                  _item(1, Icons.medication_outlined, '摆药', expansion),
                  const SizedBox(height: 12),
                  _item(0, Icons.article_outlined, '处方管理', expansion),
                ],
              ),
              if (onSignOut != null)
                _accountMenu(expansion)
              else
                Padding(
                  padding: const EdgeInsets.only(bottom: 20),
                  child: AppActionMenu(
                    tooltip: '更多操作',
                    actions: [
                      AppMenuAction('设置', () => onSelect(2), icon: Icons.settings_outlined),
                      if (onExit != null)
                        AppMenuAction('关闭软件', onExit, icon: Icons.power_settings_new),
                    ],
                    child: const Padding(
                      padding: EdgeInsets.all(12),
                      child: Icon(Icons.more_horiz_rounded),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _accountMenu(double expansion) => Padding(
    padding: EdgeInsets.fromLTRB(8 + 8 * expansion, 12, 8 + 8 * expansion, 20),
    child: AppActionMenu(
      key: const ValueKey('account-menu'),
      tooltip: '$displayName的账户菜单',
      header: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ProfileAvatar(
            asset: 'assets/images/avatars/account.png',
            label: '当前账户头像',
            size: 32,
          ),
          SizedBox(width: 12),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  displayName,
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
                SizedBox(height: 3),
                Text(
                  roleLabel,
                  style: TextStyle(fontSize: 11, color: Color(0xff858585)),
                ),
              ],
            ),
          ),
        ],
      ),
      actions: [
        AppMenuAction('设置', () => onSelect(2), icon: Icons.settings_outlined),
        AppMenuAction('退出当前用户', onSignOut, icon: Icons.logout_rounded),
        if (onExit != null)
          AppMenuAction('关闭软件', onExit, icon: Icons.power_settings_new),
      ],
      child: Padding(
        padding: EdgeInsets.only(left: 3.5 * (1 - expansion)),
        child: Row(
          children: [
            const ProfileAvatar(
              asset: 'assets/images/avatars/account.png',
              label: '管理员头像',
            ),
            if (expansion > 0) ...[
              SizedBox(width: 12 * expansion),
              Expanded(
                child: Opacity(
                  opacity: expansion,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        displayName,
                        maxLines: expansion == 1 ? null : 1,
                        overflow: TextOverflow.clip,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      SizedBox(height: 3),
                      Text(
                        roleLabel,
                        maxLines: expansion == 1 ? null : 1,
                        overflow: TextOverflow.clip,
                        style: TextStyle(
                          fontSize: 11,
                          color: Color(0xff858585),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Opacity(
                opacity: expansion,
                child: Icon(
                  Icons.unfold_more_rounded,
                  size: 17 * expansion,
                  color: const Color(0xff858585),
                ),
              ),
            ],
          ],
        ),
      ),
    ),
  );

  Widget _item(int index, IconData icon, String label, double expansion) {
    final active = selected == index;
    final color = active ? const Color(0xff242424) : const Color(0xff777777);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 7 + 5 * expansion),
      child: Tooltip(
        message: compact ? label : '',
        child: Semantics(
          label: compact ? label : null,
          button: true,
          selected: active,
          child: Material(
            color: active ? const Color(0xffefeff1) : Colors.transparent,
            borderRadius: BorderRadius.circular(16),
            child: InkWell(
              key: ValueKey('nav-$index'),
              borderRadius: BorderRadius.circular(16),
              overlayColor: const WidgetStatePropertyAll(Color(0x08000000)),
              onTap: () => onSelect(index),
              child: Container(
                constraints: const BoxConstraints(minHeight: 56),
                width: double.infinity,
                padding: EdgeInsets.symmetric(
                  horizontal: 19.5 + .5 * expansion,
                  vertical: 8,
                ),
                child: Flex(
                  mainAxisSize: MainAxisSize.min,
                  direction: Axis.horizontal,
                  children: [
                    if (index == 1)
                      SvgPicture.asset(
                        'assets/icons/capsule.svg',
                        width: 22,
                        height: 22,
                        excludeFromSemantics: true,
                      )
                    else
                      Icon(icon, size: 22, color: color),
                    if (expansion > 0) ...[
                      SizedBox(width: 14 * expansion),
                      Flexible(
                        child: Opacity(
                          opacity: expansion,
                          child: Text(
                            label,
                            maxLines: expansion == 1 ? null : 1,
                            overflow: TextOverflow.clip,
                            style: TextStyle(
                              fontSize: 14,
                              color: color,
                              fontWeight: active
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
