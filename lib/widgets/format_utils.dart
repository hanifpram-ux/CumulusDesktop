import 'package:intl/intl.dart';

/// Port of manager.js's formatSize/formatDate/getFileIcon.
String formatFileSize(int bytes) {
  if (bytes == 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.abs().toDouble();
  var unitIndex = 0;
  while (value >= 1024 && unitIndex < units.length - 1) {
    value /= 1024;
    unitIndex++;
  }
  return '${value.toStringAsFixed(unitIndex > 0 ? 1 : 0)} ${units[unitIndex]}';
}

final _dateFormat = DateFormat('d MMM yyyy HH:mm');

String formatFileDate(String isoStr) {
  if (isoStr.isEmpty) return '—';
  final date = DateTime.tryParse(isoStr);
  if (date == null) return '—';
  return _dateFormat.format(date.toLocal());
}

String getFileEmoji(String name) {
  final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
  const icons = {
    'jpg': '🖼', 'jpeg': '🖼', 'png': '🖼', 'gif': '🖼', 'webp': '🖼', 'svg': '🖼', 'bmp': '🖼',
    'mp4': '🎬', 'webm': '🎬', 'mkv': '🎬', 'avi': '🎬', 'mov': '🎬',
    'mp3': '🎵', 'wav': '🎵', 'ogg': '🎵', 'flac': '🎵',
    'pdf': '📕',
    'zip': '📦', 'rar': '📦', '7z': '📦', 'tar': '📦', 'gz': '📦',
    'json': '📋', 'xml': '📋', 'csv': '📋',
    'js': '📄', 'ts': '📄', 'py': '📄', 'html': '📄', 'css': '📄',
    'txt': '📃', 'md': '📃', 'log': '📃',
  };
  return icons[ext] ?? '📄';
}

const _previewableExtensions = {
  'jpg', 'jpeg', 'png', 'gif', 'webp', 'svg', 'bmp',
  'mp4', 'webm', 'mov',
  'txt', 'md', 'json', 'xml', 'csv', 'js', 'ts', 'py', 'html', 'css', 'log',
  'yaml', 'yml', 'toml', 'ini', 'cfg', 'srt', 'vtt',
};

bool isPreviewable(String name) {
  if (!name.contains('.')) return false;
  return _previewableExtensions.contains(name.split('.').last.toLowerCase());
}
