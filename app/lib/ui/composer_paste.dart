// 大文本粘贴转附件（part of composer.dart）。
//
// 2026-12-05 用户拍板：「阈值（8 KB / 200 行，大文本粘贴时是自动转附件」。
//
// 为什么要转：桥对 `sessions.message` 的正文没有长度限制，一段几千行的日志
// 会被整段塞进 prompt、之后每轮都重读一遍；而 WS 单帧上限只有 1 MiB
// （gateway.dart 的 defaultMaxFrameBytes），更大的文本客户端直接拒发。
// 协议本来就支持 `{type:'file', receiptId}`（bridge 的 chat-contracts.ts
// promptPartSchema 写明 receiptId 必须来自先前的上传、且在同一次 prompt 里
// 绑定），上传三步客户端早就有（bridge/gateway_upload.dart 的
// uploadAttachmentWs），只是从来没有界面入口。
//
// 触发条件是「一次性粘进来一段超过阈值的文本」，不是「输入框里有长文本」：
// 边打字边变长不转（那是用户自己在写），只有粘贴这一下才自动收成附件，
// 收完弹一条说明，用户不想要就点附件条上的叉。
part of 'composer.dart';

/// 超过这个字节数（UTF-8 编码后）就当附件。
const int kPasteFileThresholdBytes = 8 * 1024;

/// 超过这么多行也当附件：短行很多行（日志、堆栈）同样不该塞进输入框。
const int kPasteFileThresholdLines = 200;

/// 这段文本该不该转成附件。
bool shouldPasteAsFile(String text) {
  if (text.isEmpty) return false;
  if (utf8.encode(text).length >= kPasteFileThresholdBytes) return true;
  var lines = 1;
  for (var i = 0; i < text.length; i++) {
    if (text.codeUnitAt(i) == 0x0A) lines++;
  }
  return lines >= kPasteFileThresholdLines;
}

/// 在 [newText] 里找出相对 [oldText] 新插入的那一段（前缀/后缀对消）。
///
/// 拿不到（删字、整体替换、内容没变）时返回 null。只认「插入」：输入法和
/// 粘贴都只插入，把别的编辑也吞成附件会莫名其妙。
({String text, int at})? insertedPaste(String oldText, String newText) {
  if (newText == oldText || newText.length <= oldText.length) return null;
  var prefix = 0;
  final maxPrefix = oldText.length;
  while (prefix < maxPrefix &&
      oldText.codeUnitAt(prefix) == newText.codeUnitAt(prefix)) {
    prefix++;
  }
  var suffix = 0;
  while (suffix < maxPrefix - prefix &&
      oldText.codeUnitAt(oldText.length - 1 - suffix) ==
          newText.codeUnitAt(newText.length - 1 - suffix)) {
    suffix++;
  }
  final start = prefix;
  final end = newText.length - suffix;
  if (end <= start) return null;
  return (text: newText.substring(start, end), at: start);
}

/// 自动生成的附件名：`粘贴-20261205-1330.txt`。
///
/// 同一分钟粘两次会同名，但两个附件是不同的 receiptId，桥按 receiptId 区分，
/// 名字只影响用户自己分辨，所以不加序号（加了反而更难认）。
String pastedFileName(DateTime now) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '粘贴-${now.year}${two(now.month)}${two(now.day)}'
      '-${two(now.hour)}${two(now.minute)}.txt';
}

/// 「3.4 KB」这类给人看的容量（附件条上显示）。
String fileSizeLabel(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

/// 待发附件条：与待发图条同一条横排，粘进来的长文本以「名字 · 容量」显示，
/// 点叉撤回（文字不会退回输入框——那段本来就是文件内容，退回去又会超阈值）。
class _PendingFileStrip extends StatelessWidget {
  const _PendingFileStrip({
    required this.files,
    required this.colors,
    required this.onRemove,
  });

  final List<TextFileDraft> files;
  final DsColors colors;
  final ValueChanged<int> onRemove;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: DsSpacing.chipIconGap),
      child: Wrap(
        spacing: DsSpacing.settingsChipGap,
        runSpacing: DsSpacing.chipIconGap,
        children: [
          for (var i = 0; i < files.length; i++)
            Material(
              color: c.chipSelectedBg,
              borderRadius: BorderRadius.circular(DsSpacing.settingsChipRadius),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => onRemove(i),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: DsSpacing.settingsChipGap,
                    vertical: DsSpacing.chipIconGap,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.insert_drive_file_outlined,
                        size: DsSpacing.chipIconSize,
                        color: c.chipSelectedFg,
                      ),
                      const SizedBox(width: DsSpacing.chipIconGap),
                      Flexible(
                        child: Text(
                          '${files[i].name} · ${fileSizeLabel(files[i].bytes.length)}',
                          style: DsTypography.caption,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: DsSpacing.chipIconGap),
                      Icon(
                        Icons.close,
                        size: DsSpacing.chipIconSize,
                        color: c.labelTertiary,
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

extension _ComposerPaste on ComposerState {
  /// 把刚粘进来的那一大段从输入框里摘出来，收成待发附件。
  ///
  /// 返回 true = 收走了（调用方据此把 `_lastText` 对齐到摘完之后的文本）。
  bool _absorbBigPaste(String previous, String current) {
    final delta = insertedPaste(previous, current);
    if (delta == null || !shouldPasteAsFile(delta.text)) return false;
    final restored = current.substring(0, delta.at) +
        current.substring(delta.at + delta.text.length);
    _controller.value = TextEditingValue(
      text: restored,
      selection: TextSelection.collapsed(offset: delta.at),
    );
    final draft = TextFileDraft(
      name: pastedFileName(DateTime.now()),
      bytes: utf8.encode(delta.text),
    );
    _pendingTexts.add(draft);
    _announcePasteFile(draft);
    return true;
  }

  /// 转成附件后的说明（用户要知道文字没丢、到哪儿去了）。
  void _announcePasteFile(TextFileDraft draft) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          '这段文字 ${fileSizeLabel(draft.bytes.length)} 已转成附件 ${draft.name}，'
          '随下一条消息发出',
        ),
        duration: const Duration(seconds: 4),
      ),
    );
  }

  /// 点附件条上的叉：从待发队列里撤掉（下标与发送顺序一致）。
  void _removePendingFile(int index) {
    if (index < 0 || index >= _pendingTexts.length) return;
    _refresh(() => _pendingTexts.removeAt(index));
  }
}
