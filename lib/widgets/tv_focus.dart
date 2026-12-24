import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 电视上遥控器焦点用的蓝底颜色。
const Color tvFocusBlue = Color(0xFF2563EB);

/// 列表的一行：遥控器焦点停在上面时整行蓝底白字，选中但没有焦点时淡蓝底。
/// 频道列表、分组列表、点播分类列表都用它，这样哪一栏的焦点都一样显眼。
class TvFocusTile extends StatefulWidget {
  const TvFocusTile({
    super.key,
    required this.title,
    this.leading,
    this.trailing,
    this.selected = false,
    this.autofocus = false,
    this.focusNode,
    this.onTap,
    this.onLongPress,
    this.onFocusChange,
    this.onMenuKey,
    this.titleMaxLines = 1,
    this.bold = false,
  });

  final String title;
  final Widget? leading;
  final Widget? trailing;
  final bool selected;
  final bool autofocus;
  final FocusNode? focusNode;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final ValueChanged<bool>? onFocusChange;

  /// 遥控器菜单键（☰）。
  final VoidCallback? onMenuKey;
  final int titleMaxLines;
  final bool bold;

  @override
  State<TvFocusTile> createState() => _TvFocusTileState();
}

class _TvFocusTileState extends State<TvFocusTile> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    // 自己带一层透明 Material：ListTile 的底色画在最近的 Material 上，
    // 外面有一层带颜色的 Container 时，底色会被盖住（频道列表就是这样）。
    final tile = Material(type: MaterialType.transparency, child: ListTile(
      dense: true,
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      selected: widget.selected,
      // 有焦点时用实心蓝底，盖过选中的淡色和 Flutter 默认的焦点浅色。
      tileColor: _focused ? tvFocusBlue : null,
      selectedTileColor: _focused ? tvFocusBlue : primary.withValues(alpha: 0.18),
      focusColor: Colors.transparent,
      textColor: _focused ? Colors.white : null,
      iconColor: _focused ? Colors.white : null,
      selectedColor: _focused ? Colors.white : null,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      onFocusChange: (has) {
        setState(() => _focused = has);
        widget.onFocusChange?.call(has);
      },
      leading: widget.leading,
      title: Text(widget.title,
          maxLines: widget.titleMaxLines,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontWeight: widget.bold ? FontWeight.w600 : null)),
      trailing: widget.trailing == null
          ? null
          : DefaultTextStyle.merge(
              style: _focused ? const TextStyle(color: Colors.white) : null,
              child: widget.trailing!,
            ),
    ));
    if (widget.onMenuKey == null) return tile;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (node, e) {
        if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.contextMenu) {
          widget.onMenuKey!();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: tile,
    );
  }
}

/// 菜单栏上的一个按钮：图标加文字，焦点停在上面时蓝底白字。
class TvMenuButton extends StatefulWidget {
  const TvMenuButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  /// 比如搜索框正开着，按钮显示成淡蓝底。
  final bool active;

  @override
  State<TvMenuButton> createState() => _TvMenuButtonState();
}

class _TvMenuButtonState extends State<TvMenuButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final color = _focused ? Colors.white : null;
    return Material(
      color: _focused
          ? tvFocusBlue
          : widget.active
              ? primary.withValues(alpha: 0.18)
              : Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        focusColor: Colors.transparent,
        onFocusChange: (has) => setState(() => _focused = has),
        onTap: widget.onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(widget.icon, size: 20, color: color),
            const SizedBox(height: 2),
            Text(widget.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: color, fontWeight: _focused ? FontWeight.w700 : null)),
          ]),
        ),
      ),
    );
  }
}
