import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../storage/storage_client.dart';
import '../theme/app_theme.dart';

bool _isImage(String name) => RegExp(r'\.(jpg|jpeg|png|gif|webp|svg|bmp)$', caseSensitive: false).hasMatch(name);
bool _isVideo(String name) => RegExp(r'\.(mp4|webm|mov)$', caseSensitive: false).hasMatch(name);
bool _isTextFile(String name) => RegExp(
      r'\.(txt|md|json|xml|csv|js|ts|py|html|css|log|yaml|yml|toml|ini|cfg|srt|vtt|bat|sh|ps1|rb|go|rs|java|c|cpp|h)$',
      caseSensitive: false,
    ).hasMatch(name);

/// Port of manager.js's previewFile()/#preview-modal: downloads the file and
/// renders it as an image/video/text preview depending on extension.
class FilePreviewModal extends StatefulWidget {
  const FilePreviewModal({super.key, required this.storageKey, required this.client, this.customDomain = ''});

  final String storageKey;
  final StorageClient client;
  final String customDomain;

  static Future<void> show(
    BuildContext context, {
    required String storageKey,
    required StorageClient client,
    String customDomain = '',
  }) {
    return showDialog(
      context: context,
      builder: (context) => FilePreviewModal(storageKey: storageKey, client: client, customDomain: customDomain),
    );
  }

  @override
  State<FilePreviewModal> createState() => _FilePreviewModalState();
}

class _FilePreviewModalState extends State<FilePreviewModal> {
  Uint8List? _bytes;
  String? _error;
  bool _loading = true;

  String get _name {
    final trimmed = widget.storageKey.endsWith('/') ? widget.storageKey.substring(0, widget.storageKey.length - 1) : widget.storageKey;
    final parts = trimmed.split('/');
    return parts.isEmpty ? trimmed : parts.last;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final bytes = await widget.client.downloadBytes(widget.storageKey);
      if (!mounted) return;
      setState(() {
        _bytes = bytes;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AppColors.popover,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 800, maxHeight: 700),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(_name, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis),
                  ),
                  IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close, size: 18)),
                ],
              ),
            ),
            const Divider(height: 1, color: AppColors.border),
            Flexible(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: _buildBody(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 40),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Text('Failed to load preview: $_error', style: const TextStyle(color: AppColors.destructive)),
      );
    }

    final bytes = _bytes!;
    if (_isImage(_name)) {
      return ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 500),
        child: Image.memory(bytes, fit: BoxFit.contain),
      );
    }
    if (_isVideo(_name)) {
      // A full video player (e.g. via `media_kit`) is a reasonable follow-up;
      // for now show a clear message rather than a silent no-op, since Flutter
      // has no built-in video widget for arbitrary byte buffers.
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 20),
        child: Text('Video preview isn\'t available yet — use Download instead.', style: TextStyle(color: AppColors.mutedForeground)),
      );
    }
    if (_isTextFile(_name)) {
      String text;
      try {
        text = utf8.decode(bytes);
      } catch (_) {
        text = '(binary content, cannot display as text)';
      }
      return SingleChildScrollView(
        child: SelectableText(
          text,
          style: const TextStyle(fontFamily: 'Consolas', fontFamilyFallback: ['Menlo', 'monospace'], fontSize: 12.5),
        ),
      );
    }

    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 20),
      child: Text('Preview not available for this file type.', style: TextStyle(color: AppColors.mutedForeground)),
    );
  }
}
