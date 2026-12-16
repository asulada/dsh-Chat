/// DS Bot 头像（A8）：优先用 state 内联的 data URI，其次按需 avatar() 拉取，
/// 都失败退回首字母圆圈。只接受 `data:image/(png|jpeg|jpg|webp|gif);base64,`
/// 内联图（与 Android avatar.tsx 同口径），绝不自动加载外部 URL（安全）。
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../bridge/ds_bot.dart';
import '../bridge/gateway_events.dart';
import '../design/tokens.dart';

/// 从 state 的 `avatar` 字段里取内联 data URI 的字节；无或不合法返回 null。
Uint8List? dsBotAvatarBytes(Object? avatar) {
  if (avatar is! Map) return null;
  final image = avatar['image'];
  if (image is! String) return null;
  return _decodeDataUri(image);
}

/// 判断 state 的 avatar 是否带 imageRef 但没内联 image（需要按需拉取）。
String? dsBotAvatarRef(Object? avatar) {
  if (avatar is! Map) return null;
  if (avatar['image'] is String) return null;
  final ref = avatar['imageRef'];
  return ref is String && ref.isNotEmpty ? ref : null;
}

Uint8List? _decodeDataUri(String image) {
  final match = RegExp(
    r'^data:image/(png|jpe?g|webp|gif);base64,',
    caseSensitive: false,
  ).firstMatch(image);
  if (match == null) return null;
  try {
    return base64Decode(image.substring(match.end));
  } on FormatException {
    return null;
  }
}

class DsBotAvatar extends StatefulWidget {
  const DsBotAvatar({
    super.key,
    required this.colors,
    required this.name,
    required this.avatar,
    this.client,
    this.botId,
    this.roomId,
    this.radius = 18,
    this.main = false,
    this.color,
  });

  final DsColors colors;
  final String name;
  final Object? avatar;
  final DsBotClient? client;
  final String? botId;
  final String? roomId;
  final double radius;
  final bool main;

  /// Bot 身份色（ink id / #rrggbb）：无头像图时给首字母圈着色。
  final String? color;

  @override
  State<DsBotAvatar> createState() => _DsBotAvatarState();
}

class _DsBotAvatarState extends State<DsBotAvatar> {
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    _bytes = dsBotAvatarBytes(widget.avatar);
    if (_bytes == null) _hydrate();
  }

  @override
  void didUpdateWidget(DsBotAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.avatar, widget.avatar)) return;
    final inline = dsBotAvatarBytes(widget.avatar);
    if (inline != null) {
      setState(() => _bytes = inline);
    } else if (_bytes == null) {
      _hydrate();
    }
  }

  /// 有 imageRef 但无内联图时按 id 拉取（best-effort，失败静默退首字母）。
  Future<void> _hydrate() async {
    final client = widget.client;
    if (client == null || dsBotAvatarRef(widget.avatar) == null) return;
    final botId = widget.botId;
    final roomId = widget.roomId;
    if ((botId == null || botId.isEmpty) && (roomId == null || roomId.isEmpty)) {
      return;
    }
    try {
      final value = await client.avatar(botId: botId, roomId: roomId);
      final image = value['image'];
      if (!mounted || image is! String) return;
      final bytes = _decodeDataUri(image);
      if (bytes != null) setState(() => _bytes = bytes);
    } on RequestException {
      // 头像水合是尽力而为，绝不失败 state 加载。
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    final bytes = _bytes;
    // 有身份色时首字母圈用其淡染底 + 本色字（对齐官方按 bot color 着色），
    // 无身份色/有头像图时沿用原样。
    final ink = widget.color != null && widget.color!.isNotEmpty
        ? c.inkOf(widget.color)
        : null;
    return CircleAvatar(
      radius: widget.radius,
      backgroundColor: ink != null
          ? ink.withValues(alpha: c.dark ? 0.28 : 0.15)
          : c.bgOverlay,
      foregroundImage: bytes == null ? null : MemoryImage(bytes),
      child: bytes == null
          ? Text(
              widget.name.isEmpty ? '?' : widget.name.characters.first.toUpperCase(),
              style: DsTypography.smallStrong.copyWith(
                color: ink ?? c.labelPrimary,
              ),
            )
          : null,
    );
  }
}
