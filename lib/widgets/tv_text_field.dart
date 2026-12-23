import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_config.dart';

/// 输入框。手机版就是普通的 TextField。
/// 电视版：遥控器方向键直接在框之间切换，不弹键盘；在框上按 OK 才进入输入、弹出键盘，
/// 输完按键盘上的完成（或返回键）退出输入。
class TvTextField extends StatefulWidget {
  const TvTextField({
    super.key,
    required this.controller,
    this.decoration,
    this.keyboardType,
    this.obscureText = false,
    this.autocorrect = true,
    this.enableSuggestions = true,
    this.textCapitalization = TextCapitalization.none,
  });

  final TextEditingController controller;
  final InputDecoration? decoration;
  final TextInputType? keyboardType;
  final bool obscureText;
  final bool autocorrect;
  final bool enableSuggestions;
  final TextCapitalization textCapitalization;

  @override
  State<TvTextField> createState() => _TvTextFieldState();
}

class _TvTextFieldState extends State<TvTextField> {
  final _node = FocusNode();
  bool _editing = false;

  @override
  void initState() {
    super.initState();
    _node.addListener(() {
      if (!_node.hasFocus && _editing) setState(() => _editing = false);
    });
  }

  // 键盘收起（比如在键盘上按了返回键）时也退出输入，方向键马上就能换框。
  double _lastInset = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    if (isTvApp && _editing && _lastInset > 0 && inset == 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _stopEditing();
      });
    }
    _lastInset = inset;
  }

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  void _stopEditing() {
    if (_editing) setState(() => _editing = false);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (_editing) {
      // 输入中按返回键：先退出输入，焦点留在这个框。
      if (k == LogicalKeyboardKey.goBack || k == LogicalKeyboardKey.escape) {
        _stopEditing();
        return KeyEventResult.handled;
      }
      // 输入中键盘被返回键收起了，再按 OK 重新弹出键盘。
      if (k == LogicalKeyboardKey.select ||
          k == LogicalKeyboardKey.enter ||
          k == LogicalKeyboardKey.numpadEnter ||
          k == LogicalKeyboardKey.gameButtonA) {
        SystemChannels.textInput.invokeMethod<void>('TextInput.show');
        return KeyEventResult.handled;
      }
      // 键盘收起后按上下键：直接退出输入并换框（键盘还在时上下键由键盘自己处理，到不了这里）。
      if (k != LogicalKeyboardKey.arrowUp && k != LogicalKeyboardKey.arrowDown) {
        return KeyEventResult.ignored;
      }
      _stopEditing();
    }
    if (k == LogicalKeyboardKey.select ||
        k == LogicalKeyboardKey.enter ||
        k == LogicalKeyboardKey.numpadEnter ||
        k == LogicalKeyboardKey.gameButtonA) {
      setState(() => _editing = true);
      final c = widget.controller;
      c.selection = TextSelection.collapsed(offset: c.text.length);
      return KeyEventResult.handled;
    }
    TraversalDirection? dir;
    if (k == LogicalKeyboardKey.arrowUp) dir = TraversalDirection.up;
    if (k == LogicalKeyboardKey.arrowDown) dir = TraversalDirection.down;
    if (k == LogicalKeyboardKey.arrowLeft) dir = TraversalDirection.left;
    if (k == LogicalKeyboardKey.arrowRight) dir = TraversalDirection.right;
    if (dir == null) return KeyEventResult.ignored;
    if (!_node.focusInDirection(dir)) {
      if (dir == TraversalDirection.down || dir == TraversalDirection.right) {
        _node.nextFocus();
      } else {
        _node.previousFocus();
      }
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    if (!isTvApp) {
      return TextField(
        controller: widget.controller,
        decoration: widget.decoration,
        keyboardType: widget.keyboardType,
        obscureText: widget.obscureText,
        autocorrect: widget.autocorrect,
        enableSuggestions: widget.enableSuggestions,
        textCapitalization: widget.textCapitalization,
      );
    }
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onKey,
      child: TextField(
        controller: widget.controller,
        focusNode: _node,
        // 没按 OK 之前是只读的，不会弹键盘。
        readOnly: !_editing,
        showCursor: _editing,
        decoration: widget.decoration,
        keyboardType: widget.keyboardType,
        obscureText: widget.obscureText,
        autocorrect: widget.autocorrect,
        enableSuggestions: widget.enableSuggestions,
        textCapitalization: widget.textCapitalization,
        onTap: () {
          if (!_editing) setState(() => _editing = true);
        },
        onEditingComplete: _stopEditing,
        onSubmitted: (_) => _stopEditing(),
        onTapOutside: (_) => _stopEditing(),
      ),
    );
  }
}
