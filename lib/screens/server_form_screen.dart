import 'dart:async';

import 'package:dio/dio.dart' show DioException;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../servers/protocol_info.dart';
import '../servers/server_config.dart';
import '../servers/server_providers.dart';
import '../servers/server_repository.dart';
import '../storage/storage_client_factory.dart';
import '../storage/storage_models.dart';
import '../storage/tree_storage_client.dart' show StorageOperationException;
import '../storage/trusted_hosts.dart';
import '../theme/app_theme.dart';
import '../widgets/app_button.dart';
import '../widgets/host_trust_dialog.dart';
import '../widgets/labeled_field.dart';

/// Add/edit server form. Mirrors manager.js's setupFormForProtocol / getSetupFormValues
/// / setup-test / setup-save handlers, adapted to Flutter state instead of raw DOM.
class ServerFormScreen extends ConsumerStatefulWidget {
  const ServerFormScreen({super.key, this.existing, required this.onDone, required this.onCancel});

  /// Null when creating a new server.
  final ServerConfig? existing;
  final ValueChanged<String> onDone; // called with the connected server id
  final VoidCallback onCancel;

  @override
  ConsumerState<ServerFormScreen> createState() => _ServerFormScreenState();
}

class _ServerFormScreenState extends ConsumerState<ServerFormScreen> {
  late StorageProtocol _protocol;
  final _nameController = TextEditingController();
  final Map<String, TextEditingController> _fieldControllers = {};

  bool _testing = false;
  bool _saving = false;
  bool _testPassed = false;
  String? _errorText;
  String? _successText;

  @override
  void initState() {
    super.initState();
    _protocol = widget.existing?.protocol ?? StorageProtocol.r2;
    _nameController.text = widget.existing?.name ?? '';
    _rebuildFieldControllers();
  }

  void _rebuildFieldControllers() {
    final info = ProtocolRegistry.infoFor(_protocol);
    _fieldControllers.clear();
    for (final fieldName in info.fields) {
      final existingValue = fieldName == 'customDomain'
          ? (widget.existing?.customDomain ?? '')
          : (widget.existing?.field(fieldName) ?? '');
      _fieldControllers[fieldName] = TextEditingController(text: existingValue);
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    for (final c in _fieldControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  ServerConfig? _collectConfig() {
    final info = ProtocolRegistry.infoFor(_protocol);
    final fields = <String, String>{};
    for (final fieldName in info.fields) {
      if (fieldName == 'customDomain') continue;
      final config = ProtocolRegistry.fieldConfig[fieldName];
      if (config == null) continue;
      final value = _fieldControllers[fieldName]?.text.trim() ?? '';
      if (config.required && value.isEmpty) {
        setState(() => _errorText = '${config.label} is required');
        return null;
      }
      fields[fieldName] = value;
    }

    final name = _nameController.text.trim();
    final now = DateTime.now();
    return ServerConfig(
      id: widget.existing?.id ?? ServerRepository.generateId(),
      name: name.isNotEmpty ? name : '${info.name} Server',
      protocol: _protocol,
      createdAt: widget.existing?.createdAt ?? now,
      updatedAt: now,
      customDomain: _fieldControllers['customDomain']?.text.trim() ?? widget.existing?.customDomain ?? '',
      fields: fields,
    );
  }

  Future<void> _testConnection() async {
    final config = _collectConfig();
    if (config == null) return;
    setState(() {
      _testing = true;
      _errorText = null;
      _successText = null;
    });

    String? error;
    final client = createStorageClient(config);
    try {
      // Asked at most twice: accepting the server's identity is followed by
      // one more attempt, which then also checks the login.
      for (var attempt = 0; attempt < 2; attempt++) {
        try {
          await client.testConnection();
          error = null;
          break;
        } on HostTrustException catch (e) {
          error = 'Not connected: the server\'s identity was not accepted.';
          if (!mounted || !await showHostTrustDialog(context, e)) break;
          await const TrustedHosts().trust(e);
        }
      }
    } on StorageOperationException catch (e) {
      error = e.toString();
    } on StorageException catch (e) {
      error = switch (e.statusCode) {
        401 || 403 => 'The server refused access (${e.statusCode}). Check the credentials.',
        404 => 'Not found (404). Check the address${config.protocol.isS3Family ? ' and bucket name' : ''}.',
        _ => 'The server answered with an error (${e.statusCode}).',
      };
    } on DioException {
      error = 'Could not reach the server. Check the address and your internet connection.';
    } catch (e) {
      error = e.toString();
    } finally {
      unawaited(client.close());
    }

    if (!mounted) return;
    setState(() {
      _testing = false;
      _testPassed = error == null;
      _errorText = error;
      _successText = error == null ? 'Connected successfully.' : null;
    });
  }

  Future<void> _save() async {
    final config = _collectConfig();
    if (config == null) return;
    setState(() => _saving = true);

    try {
      final notifier = ref.read(serverListProvider.notifier);
      if (widget.existing != null) {
        await notifier.updateServer(config);
      } else {
        await notifier.addServer(config);
      }
      if (!mounted) return;
      widget.onDone(config.id);
    } on PlatformException catch (e) {
      // The system's key store is locked, missing, or access was denied.
      if (mounted) {
        setState(() => _errorText = 'Could not save: your system\'s password store is not available. Unlock it and '
            'try again. (${e.message ?? e.code})');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final info = ProtocolRegistry.infoFor(_protocol);
    final isEdit = widget.existing != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(isEdit ? 'Edit Server' : 'New Server', style: Theme.of(context).textTheme.titleMedium),
            TextButton.icon(
              onPressed: widget.onCancel,
              icon: const Icon(Icons.arrow_back, size: 15),
              label: const Text('Back'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        LabeledField(
          config: const FieldConfig(
            label: 'Server Name',
            type: FieldType.text,
            placeholder: 'My Server',
            required: false,
          ),
          controller: _nameController,
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Protocol',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: AppColors.foreground),
              ),
              const SizedBox(height: 6),
              SizedBox(
                height: AppSizes.formInputHeight,
                child: DropdownButtonFormField<StorageProtocol>(
                  initialValue: _protocol,
                  dropdownColor: AppColors.popover,
                  style: const TextStyle(fontSize: 13.5, color: AppColors.foreground),
                  decoration: const InputDecoration(),
                  items: [
                    for (final entry in ProtocolRegistry.allProtocols)
                      DropdownMenuItem(
                        value: entry.protocol,
                        child: Text(ProtocolRegistry.infoFor(entry.protocol).name),
                      ),
                  ],
                  onChanged: (value) {
                    if (value == null) return;
                    setState(() {
                      _protocol = value;
                      _rebuildFieldControllers();
                      _testPassed = false;
                      _errorText = null;
                      _successText = null;
                    });
                  },
                ),
              ),
            ],
          ),
        ),
        for (final fieldName in info.fields)
          if (ProtocolRegistry.fieldConfig[fieldName] != null)
            LabeledField(
              config: ProtocolRegistry.fieldConfig[fieldName]!,
              controller: _fieldControllers[fieldName]!,
            ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: AppButton(
                label: _testing ? 'Testing...' : 'Test Connection',
                variant: AppButtonVariant.primary,
                loading: _testing,
                onPressed: _testing ? null : _testConnection,
                expand: true,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: AppButton(
                label: _saving ? 'Saving...' : 'Save & Connect',
                variant: AppButtonVariant.primary,
                loading: _saving,
                onPressed: (_testPassed && !_saving) ? _save : null,
                expand: true,
              ),
            ),
          ],
        ),
        if (_errorText != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.destructive.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(AppRadius.sm),
                border: Border.all(color: AppColors.destructive.withValues(alpha: 0.3)),
              ),
              child: Text(_errorText!, style: const TextStyle(color: AppColors.destructive, fontSize: 12.5)),
            ),
          ),
        if (_successText != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.success.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(AppRadius.sm),
                border: Border.all(color: AppColors.success.withValues(alpha: 0.3)),
              ),
              child: Text(_successText!, style: const TextStyle(color: AppColors.success, fontSize: 12.5)),
            ),
          ),
      ],
    );
  }
}
