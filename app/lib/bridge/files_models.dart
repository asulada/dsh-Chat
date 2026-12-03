/// 文件 / 回收站 / 传输 / 附件帧的应答模型（纯数据，不含传输逻辑）。
///
/// 协议事实来源（dsh-remote-bridge，2026-12-03 HEAD）：
/// - `ws-files.ts:289-292` `file-written {rootId,path,size,sha256}`；
///   `:320` `file-renamed {rootId,from,to}`；
///   `:333-336` `file-deleted {rootId,path,trashId}`；
///   `:347-366` `trash-list {entries:[{trashId,rootId,path,kind,deletedAt,size}]}`，
///   `deletedAt` 为 epoch 毫秒（SQLite `createdAt`）；
///   `:407` `trash-restored {rootId,path}`。
/// - `ws-file-transfer.ts:333-343` `file-resolved {sessionId,path,name,mediaType,size,modifiedAt}`；
///   `:473-480` `file-download-opened {transferId,sessionId,path,name,mediaType,size,chunkBytes}`；
///   `:526-543` `file-download-chunk {transferId,offset,data,eof,sha256?}`，
///   `sha256` 只在 `eof` 帧出现且是**整文件**哈希；
///   `:661-667` `file-upload-opened {uploadId,sessionId,name,size,chunkBytes,maxBytes,idleTimeoutMs}`；
///   `:714-717` `file-upload-chunk-accepted {uploadId,sessionId,nextOffset}`；
///   `:804-811` `file-upload-completed {uploadId,sessionId,receiptId,file,sha256}`；
///   `:850-870` `file-upload-status`（`uploading` 带 offset/size，完成态带 receipt/file/sha256）。
/// - `ws-basic.ts:136-152` `attachment {receiptId,name?}`。
///
/// 解析口径：桥加字段不算破坏（只增不撤），未知键忽略；缺字段按空值/0/null
/// 兜底，不抛异常。布尔只认 `true`；数字兼容 JSON double。
library;

import 'dart:convert';
import 'dart:typed_data';

import 'binary_frames.dart';

String _str(Object? v) => v is String ? v : (v == null ? '' : '$v');

int _int(Object? v) =>
    v is int ? v : (v is num ? v.toInt() : (v is String ? int.tryParse(v) ?? 0 : 0));

int? _intOrNull(Object? v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v);
  return null;
}

bool _bool(Object? v) => v == true;

Map<String, dynamic>? _obj(Object? v) =>
    v is Map ? Map<String, dynamic>.from(v) : null;

/// base64 → 字节。坏数据按空块兜底（容忍半截帧，不炸整个传输）。
Uint8List _b64(Object? v) {
  if (v is! String || v.isEmpty) return Uint8List(0);
  try {
    return base64.decode(v);
  } on FormatException {
    return Uint8List(0);
  }
}

List<TrashEntry> _trashEntries(Object? v) {
  if (v is! List) return const [];
  return [
    for (final item in v)
      if (_obj(item) case final Map<String, dynamic> map) TrashEntry.fromJson(map),
  ];
}

/// `file-write` 应答（`ws-files.ts:289-292`）。[sha256] 是实际落盘内容哈希。
class FileWriteResult {
  const FileWriteResult({
    required this.rootId,
    required this.path,
    required this.size,
    required this.sha256,
  });
  final String rootId;
  final String path;
  final int size;
  final String sha256;

  factory FileWriteResult.fromJson(Map<String, dynamic> j) => FileWriteResult(rootId: _str(j['rootId']), path: _str(j['path']), size: _int(j['size']), sha256: _str(j['sha256']));

  Map<String, dynamic> toJson() =>
      {'rootId': rootId, 'path': path, 'size': size, 'sha256': sha256};
}

/// `file-rename` 应答（`ws-files.ts:320`）；[to] 是根内新相对路径。
class FileRenameResult {
  const FileRenameResult({
    required this.rootId,
    required this.from,
    required this.to,
  });
  final String rootId;
  final String from;
  final String to;

  factory FileRenameResult.fromJson(Map<String, dynamic> j) => FileRenameResult(rootId: _str(j['rootId']), from: _str(j['from']), to: _str(j['to']));

  Map<String, dynamic> toJson() =>
      {'rootId': rootId, 'from': from, 'to': to};
}

/// `file-delete` 应答（`ws-files.ts:333-336`）：桥移入回收站，[trashId] 可恢复。
class FileDeleteResult {
  const FileDeleteResult({
    required this.rootId,
    required this.path,
    required this.trashId,
  });
  final String rootId;
  final String path;
  final String trashId;

  factory FileDeleteResult.fromJson(Map<String, dynamic> j) => FileDeleteResult(rootId: _str(j['rootId']), path: _str(j['path']), trashId: _str(j['trashId']));

  Map<String, dynamic> toJson() =>
      {'rootId': rootId, 'path': path, 'trashId': trashId};
}

/// 回收站一条记录（`ws-files.ts:349-356`）。
class TrashEntry {
  const TrashEntry({
    required this.trashId,
    required this.rootId,
    required this.path,
    required this.kind,
    required this.deletedAtMs,
    required this.size,
  });
  final String trashId;
  final String rootId;
  final String path;

  /// `file` / `dir` / 桥内部值，按原始字符串保留。
  final String kind;

  /// 删除时间（epoch 毫秒）。
  final int deletedAtMs;

  /// 目录条目由桥给 0。
  final int size;

  DateTime get deletedAt => DateTime.fromMillisecondsSinceEpoch(deletedAtMs);

  factory TrashEntry.fromJson(Map<String, dynamic> j) => TrashEntry(
    trashId: _str(j['trashId']),
    rootId: _str(j['rootId']),
    path: _str(j['path']),
    kind: _str(j['kind']),
    deletedAtMs: _int(j['deletedAt']),
    size: _int(j['size']),
  );

  Map<String, dynamic> toJson() => {'trashId': trashId, 'rootId': rootId, 'path': path, 'kind': kind, 'deletedAt': deletedAtMs, 'size': size,};
}

/// `trash-list` 应答（`ws-files.ts:347-366`）。
class TrashList {
  const TrashList({required this.entries});
  final List<TrashEntry> entries;

  bool get isEmpty => entries.isEmpty;

  factory TrashList.fromJson(Map<String, dynamic> j) =>
      TrashList(entries: _trashEntries(j['entries']));

  Map<String, dynamic> toJson() =>
      {'entries': [for (final e in entries) e.toJson()]};
}

/// `trash-restore` 应答（`ws-files.ts:407`）。
class TrashRestoreResult {
  const TrashRestoreResult({required this.rootId, required this.path});
  final String rootId;
  final String path;

  factory TrashRestoreResult.fromJson(Map<String, dynamic> j) =>
      TrashRestoreResult(rootId: _str(j['rootId']), path: _str(j['path']));

  Map<String, dynamic> toJson() => {'rootId': rootId, 'path': path};
}

/// `file-resolve` 应答（`ws-file-transfer.ts:333-343`），会话沙箱投影。
///
/// 不复用 REST 的 `ResolvedFile`（`gateway_rest.dart:200`，字段 rootId/... 不同）。
class FileResolveResult {
  const FileResolveResult({
    required this.sessionId,
    required this.path,
    required this.name,
    required this.mediaType,
    required this.size,
    required this.modifiedAtMs,
  });
  final String sessionId;
  final String path;
  final String name;

  /// 不确定时为 `application/octet-stream`。
  final String mediaType;
  final int size;

  /// 修改时间（epoch 毫秒）。
  final int modifiedAtMs;

  DateTime get modifiedAt => DateTime.fromMillisecondsSinceEpoch(modifiedAtMs);

  factory FileResolveResult.fromJson(Map<String, dynamic> j) => FileResolveResult(sessionId: _str(j['sessionId']), path: _str(j['path']), name: _str(j['name']), mediaType: _str(j['mediaType']), size: _int(j['size']), modifiedAtMs: _int(j['modifiedAt']));

  Map<String, dynamic> toJson() => {'sessionId': sessionId, 'path': path, 'name': name, 'mediaType': mediaType, 'size': size, 'modifiedAt': modifiedAtMs,};
}

/// `file-download-open` 应答（`ws-file-transfer.ts:473-480`）。
///
/// [chunkBytes] 只是单次读取窗口建议；整文件要按 offset 反复读。
class DownloadOpenResult {
  const DownloadOpenResult({
    required this.sessionId,
    required this.transferId,
    required this.path,
    required this.name,
    required this.mediaType,
    required this.size,
    required this.chunkBytes,
  });
  final String sessionId;
  final String transferId;
  final String path;
  final String name;
  final String mediaType;

  /// 整个文件字节数。
  final int size;
  final int chunkBytes;

  factory DownloadOpenResult.fromJson(Map<String, dynamic> j) => DownloadOpenResult(sessionId: _str(j['sessionId']), transferId: _str(j['transferId']), path: _str(j['path']), name: _str(j['name']), mediaType: _str(j['mediaType']), size: _int(j['size']), chunkBytes: _int(j['chunkBytes']));

  Map<String, dynamic> toJson() => {'sessionId': sessionId, 'transferId': transferId, 'path': path, 'name': name, 'mediaType': mediaType, 'size': size, 'chunkBytes': chunkBytes,};
}

/// 一次下载块；文本帧与二进制帧（[BinaryChunk] kind=download）归一到这里。
class DownloadChunk {
  const DownloadChunk({
    required this.transferId,
    required this.offset,
    required this.data,
    required this.eof,
    this.sha256,
  });
  final String transferId;

  /// 本块在整文件中的起始偏移。
  final int offset;
  final Uint8List data;

  /// 是否已读到文件末尾。
  final bool eof;

  /// 仅文本 `eof` 帧携带：**整文件** SHA-256（`ws-file-transfer.ts:531`）。
  /// 二进制帧路径没有该字段，要校验就自己算整文件哈希。
  final String? sha256;

  int get length => data.length;
  String get dataBase64 => base64.encode(data);

  factory DownloadChunk.fromJson(Map<String, dynamic> j) => DownloadChunk(
    transferId: _str(j['transferId']),
    offset: _int(j['offset']),
    data: _b64(j['data']),
    eof: _bool(j['eof']),
    sha256: j['sha256'] is String && (j['sha256'] as String).isNotEmpty
        ? j['sha256'] as String
        : null,
  );

  /// 二进制下载帧（kind=2）→ 同一模型；[sha256] 恒为 null。
  factory DownloadChunk.fromBinary(BinaryChunk chunk) => DownloadChunk(
    transferId: chunk.id,
    offset: chunk.offset,
    data: chunk.payload,
    eof: chunk.eof,
  );

  Map<String, dynamic> toJson() => {'transferId': transferId, 'offset': offset, 'data': dataBase64, 'eof': eof, if (sha256 != null) 'sha256': sha256,};
}

/// `file-upload-open` 应答（`ws-file-transfer.ts:661-667`）。
class UploadOpenResult {
  const UploadOpenResult({
    required this.uploadId,
    required this.sessionId,
    required this.name,
    required this.size,
    required this.chunkBytes,
    required this.maxBytes,
    required this.idleTimeoutMs,
  });
  final String uploadId;
  final String sessionId;
  final String name;

  /// 声明要传的总字节数（finish 时实收必须一致）。
  final int size;

  /// 单块上限，默认 256 KiB（`ws-protocol.ts:130`）。
  final int chunkBytes;

  /// 单文件上限，默认 512 MiB。
  final int maxBytes;

  /// 空闲超时，默认 120000 ms（`ws-file-transfer.ts:125`）。
  final int idleTimeoutMs;

  factory UploadOpenResult.fromJson(Map<String, dynamic> j) => UploadOpenResult(uploadId: _str(j['uploadId']), sessionId: _str(j['sessionId']), name: _str(j['name']), size: _int(j['size']), chunkBytes: _int(j['chunkBytes']), maxBytes: _int(j['maxBytes']), idleTimeoutMs: _int(j['idleTimeoutMs']));

  Map<String, dynamic> toJson() => {'uploadId': uploadId, 'sessionId': sessionId, 'name': name, 'size': size, 'chunkBytes': chunkBytes, 'maxBytes': maxBytes, 'idleTimeoutMs': idleTimeoutMs,};
}

/// `file-upload-chunk-accepted`（`ws-file-transfer.ts:714-717`）。
///
/// 在桥的 `REQUEST_ID_ECHO_EXCLUDED` 表里（`ws-protocol.ts:1052-1069`），
/// 只能按 [uploadId] + [nextOffset] 归集与校验。
class UploadChunkAccepted {
  const UploadChunkAccepted({
    required this.uploadId,
    required this.sessionId,
    required this.nextOffset,
  });
  final String uploadId;
  final String sessionId;

  /// 服务端已收到的下一个字节位置；不等就从此处重发。
  final int nextOffset;

  factory UploadChunkAccepted.fromJson(Map<String, dynamic> j) => UploadChunkAccepted(uploadId: _str(j['uploadId']), sessionId: _str(j['sessionId']), nextOffset: _int(j['nextOffset']));

  Map<String, dynamic> toJson() =>
      {'uploadId': uploadId, 'sessionId': sessionId, 'nextOffset': nextOffset};
}

/// `file-upload-completed.file`（`ws-file-transfer.ts:809`）。
class UploadFileRef {
  const UploadFileRef({
    required this.attachmentId,
    required this.name,
    required this.bytes,
  });
  final String attachmentId;
  final String name;
  final int bytes;

  factory UploadFileRef.fromJson(Map<String, dynamic> j) => UploadFileRef(
    attachmentId: _str(j['attachmentId']),
    name: _str(j['name']),
    bytes: _int(j['bytes']),
  );

  Map<String, dynamic> toJson() =>
      {'attachmentId': attachmentId, 'name': name, 'bytes': bytes};
}

/// `file-upload-finish` 应答（`ws-file-transfer.ts:804-811`）。
class UploadCompleted {
  const UploadCompleted({
    required this.uploadId,
    required this.sessionId,
    required this.receiptId,
    required this.file,
    required this.sha256,
  });
  final String uploadId;
  final String sessionId;

  /// 落库回执，可直接作为消息附件引用。
  final String receiptId;
  final UploadFileRef file;

  /// 服务端算出的整文件 SHA-256。
  final String sha256;

  factory UploadCompleted.fromJson(Map<String, dynamic> j) {
    final f = _obj(j['file']);
    return UploadCompleted(
      uploadId: _str(j['uploadId']),
      sessionId: _str(j['sessionId']),
      receiptId: _str(j['receiptId']),
      file: f == null
          ? const UploadFileRef(attachmentId: '', name: '', bytes: 0)
          : UploadFileRef.fromJson(f),
      sha256: _str(j['sha256']),
    );
  }

  Map<String, dynamic> toJson() => {'uploadId': uploadId, 'sessionId': sessionId, 'receiptId': receiptId, 'file': file.toJson(), 'sha256': sha256,};
}

/// `file-upload-status` 应答（`ws-file-transfer.ts:850-870`）。
///
/// 已结束结果按设备保留 2 分钟，重连可查；`uploading` 只与原连接绑定，
/// 连接关闭即清理（`ws-file-transfer.ts:120-126, 892-900`），不能跨连接续传。
class UploadStatus {
  const UploadStatus({
    required this.uploadId,
    required this.state,
    required this.sessionId,
    this.offset,
    this.size,
    this.receiptId,
    this.file,
    this.sha256,
  });

  /// `uploading` / `completed` / `cancelled`。
  final String state;
  final String uploadId;
  final String sessionId;

  /// 仅 `uploading` 有值。
  final int? offset;

  /// 仅 `uploading` 有值。
  final int? size;
  final String? receiptId;
  final UploadFileRef? file;
  final String? sha256;

  bool get isUploading => state == 'uploading';
  bool get isCompleted => state == 'completed';
  bool get isCancelled => state == 'cancelled';

  factory UploadStatus.fromJson(Map<String, dynamic> j) {
    final f = _obj(j['file']);
    final rid = j['receiptId'];
    final hash = j['sha256'];
    return UploadStatus(
      uploadId: _str(j['uploadId']),
      state: _str(j['state']),
      sessionId: _str(j['sessionId']),
      offset: _intOrNull(j['offset']),
      size: _intOrNull(j['size']),
      receiptId: rid is String && rid.isNotEmpty ? rid : null,
      file: f == null ? null : UploadFileRef.fromJson(f),
      sha256: hash is String && hash.isNotEmpty ? hash : null,
    );
  }

  Map<String, dynamic> toJson() => {'uploadId': uploadId, 'state': state, 'sessionId': sessionId, if (offset != null) 'offset': offset, if (size != null) 'size': size, if (receiptId != null) 'receiptId': receiptId, if (file != null) 'file': file!.toJson(), if (sha256 != null) 'sha256': sha256,};
}

/// `attachment` 单帧应答（`ws-basic.ts:149`）。
class AttachmentReceipt {
  const AttachmentReceipt({required this.receiptId, this.name});
  final String receiptId;

  /// 桥在 `receipt.name` 为空时回 null。
  final String? name;

  factory AttachmentReceipt.fromJson(Map<String, dynamic> j) {
    final name = j['name'];
    return AttachmentReceipt(
      receiptId: _str(j['receiptId']),
      name: name is String && name.isNotEmpty ? name : null,
    );
  }

  Map<String, dynamic> toJson() =>
      {'receiptId': receiptId, if (name != null) 'name': name};
}
