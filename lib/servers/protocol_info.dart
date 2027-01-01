import 'package:flutter/material.dart';

enum StorageProtocol {
  r2('r2'),
  s3('s3'),
  b2('b2'),
  gcs('gcs'),
  wasabi('wasabi'),
  doSpaces('do-spaces'),
  minio('minio'),
  s3Compatible('s3-compatible'),
  webdav('webdav'),
  sftp('sftp'),
  ftp('ftp');

  const StorageProtocol(this.id);
  final String id;

  static StorageProtocol fromId(String id) {
    return StorageProtocol.values.firstWhere(
      (p) => p.id == id,
      orElse: () => StorageProtocol.s3Compatible,
    );
  }

  bool get isS3Family => !const {webdav, sftp, ftp}.contains(this);
}

enum FieldType { text, password, filePath, choice }

class FieldConfig {
  const FieldConfig({
    required this.label,
    required this.type,
    required this.placeholder,
    required this.required,
    this.hint,
    this.choices = const {},
    this.choiceWarnings = const {},
  });

  final String label;
  final FieldType type;
  final String placeholder;
  final bool required;
  final String? hint;

  /// For [FieldType.choice]: stored value to label. The first is the default.
  final Map<String, String> choices;

  /// Warning to show under the field while a given choice is selected.
  final Map<String, String> choiceWarnings;
}

class ProtocolInfo {
  const ProtocolInfo({
    required this.name,
    required this.iconLabel,
    required this.iconColor,
    required this.fields,
    required this.category,
  });

  final String name;
  final String iconLabel;
  final Color iconColor;
  final List<String> fields;
  final String category; // "s3" | "webdav"
}

/// Port of server-manager.js's getProtocolInfo / getAllProtocols / getFieldConfig.
class ProtocolRegistry {
  ProtocolRegistry._();

  static const Map<StorageProtocol, ProtocolInfo> _protocols = {
    StorageProtocol.r2: ProtocolInfo(
      name: 'Cloudflare R2',
      iconLabel: 'R2',
      iconColor: Color(0xFFF6821F),
      fields: ['accessKeyId', 'secretAccessKey', 'accountId', 'bucket', 'customDomain'],
      category: 's3',
    ),
    StorageProtocol.s3: ProtocolInfo(
      name: 'Amazon S3',
      iconLabel: 'S3',
      iconColor: Color(0xFFFF9900),
      fields: ['accessKeyId', 'secretAccessKey', 'region', 'bucket', 'endpoint', 'customDomain'],
      category: 's3',
    ),
    StorageProtocol.b2: ProtocolInfo(
      name: 'Backblaze B2',
      iconLabel: 'B2',
      iconColor: Color(0xFFE03526),
      fields: ['accessKeyId', 'secretAccessKey', 'region', 'bucket', 'endpoint', 'customDomain'],
      category: 's3',
    ),
    StorageProtocol.gcs: ProtocolInfo(
      name: 'Google Cloud Storage',
      iconLabel: 'GC',
      iconColor: Color(0xFF4285F4),
      fields: ['accessKeyId', 'secretAccessKey', 'region', 'bucket', 'endpoint', 'customDomain'],
      category: 's3',
    ),
    StorageProtocol.wasabi: ProtocolInfo(
      name: 'Wasabi',
      iconLabel: 'WA',
      iconColor: Color(0xFF56B847),
      fields: ['accessKeyId', 'secretAccessKey', 'region', 'bucket', 'endpoint', 'customDomain'],
      category: 's3',
    ),
    StorageProtocol.doSpaces: ProtocolInfo(
      name: 'DigitalOcean Spaces',
      iconLabel: 'DO',
      iconColor: Color(0xFF0080FF),
      fields: ['accessKeyId', 'secretAccessKey', 'region', 'bucket', 'endpoint', 'customDomain'],
      category: 's3',
    ),
    StorageProtocol.minio: ProtocolInfo(
      name: 'MinIO',
      iconLabel: 'MI',
      iconColor: Color(0xFFC72C48),
      fields: ['accessKeyId', 'secretAccessKey', 'region', 'bucket', 'endpoint', 'customDomain'],
      category: 's3',
    ),
    StorageProtocol.s3Compatible: ProtocolInfo(
      name: 'S3-Compatible',
      iconLabel: 'S3',
      iconColor: Color(0xFF89B4FA),
      fields: ['accessKeyId', 'secretAccessKey', 'region', 'bucket', 'endpoint', 'customDomain'],
      category: 's3',
    ),
    StorageProtocol.webdav: ProtocolInfo(
      name: 'WebDAV',
      iconLabel: 'WD',
      iconColor: Color(0xFFCBA6F7),
      fields: ['serverUrl', 'username', 'password', 'basePath', 'customDomain'],
      category: 'webdav',
    ),
    StorageProtocol.sftp: ProtocolInfo(
      name: 'SFTP',
      iconLabel: 'SF',
      iconColor: Color(0xFF14B8A6),
      fields: ['host', 'port', 'username', 'password', 'privateKeyPath', 'passphrase', 'remotePath', 'customDomain'],
      category: 'sftp',
    ),
    StorageProtocol.ftp: ProtocolInfo(
      name: 'FTP / FTPS',
      iconLabel: 'FT',
      iconColor: Color(0xFF6366F1),
      fields: ['host', 'port', 'ftpSecurity', 'username', 'password', 'remotePath', 'customDomain'],
      category: 'ftp',
    ),
  };

  static ProtocolInfo infoFor(StorageProtocol protocol) =>
      _protocols[protocol] ?? _protocols[StorageProtocol.s3Compatible]!;

  static const List<({StorageProtocol protocol, String group})> allProtocols = [
    (protocol: StorageProtocol.r2, group: 'Object Storage'),
    (protocol: StorageProtocol.s3, group: 'Object Storage'),
    (protocol: StorageProtocol.b2, group: 'Object Storage'),
    (protocol: StorageProtocol.gcs, group: 'Object Storage'),
    (protocol: StorageProtocol.wasabi, group: 'Object Storage'),
    (protocol: StorageProtocol.doSpaces, group: 'Object Storage'),
    (protocol: StorageProtocol.minio, group: 'Object Storage'),
    (protocol: StorageProtocol.s3Compatible, group: 'Object Storage'),
    (protocol: StorageProtocol.webdav, group: 'Other'),
    (protocol: StorageProtocol.sftp, group: 'Other'),
    (protocol: StorageProtocol.ftp, group: 'Other'),
  ];

  static const Map<String, FieldConfig> fieldConfig = {
    'accessKeyId': FieldConfig(
      label: 'Access Key ID',
      type: FieldType.text,
      placeholder: 'e.g. AKIAIOSFODNN7...',
      required: true,
    ),
    'secretAccessKey': FieldConfig(
      label: 'Secret Access Key',
      type: FieldType.password,
      placeholder: 'Your secret access key',
      required: true,
    ),
    'accountId': FieldConfig(
      label: 'Account ID',
      type: FieldType.text,
      placeholder: 'Cloudflare Account ID',
      required: true,
      hint: 'Found in Cloudflare Dashboard → R2 → Overview',
    ),
    'bucket': FieldConfig(
      label: 'Bucket Name',
      type: FieldType.text,
      placeholder: 'my-bucket',
      required: true,
    ),
    'region': FieldConfig(
      label: 'Region',
      type: FieldType.text,
      placeholder: 'e.g. us-east-1, auto',
      required: false,
    ),
    'endpoint': FieldConfig(
      label: 'Endpoint URL',
      type: FieldType.text,
      placeholder: 'https://s3.region.amazonaws.com',
      required: false,
      hint: 'Leave blank for default',
    ),
    'customDomain': FieldConfig(
      label: 'Custom Domain (Optional)',
      type: FieldType.text,
      placeholder: 'https://cdn.example.com',
      required: false,
      hint: 'Public domain for copying URLs',
    ),
    'serverUrl': FieldConfig(
      label: 'Server URL',
      type: FieldType.text,
      placeholder: 'https://dav.example.com',
      required: true,
    ),
    'username': FieldConfig(
      label: 'Username',
      type: FieldType.text,
      placeholder: 'username',
      required: false,
    ),
    'password': FieldConfig(
      label: 'Password',
      type: FieldType.password,
      placeholder: 'password',
      required: false,
    ),
    'basePath': FieldConfig(
      label: 'Base Path',
      type: FieldType.text,
      placeholder: '/',
      required: false,
      hint: 'Root path on the server',
    ),
    'host': FieldConfig(
      label: 'Host',
      type: FieldType.text,
      placeholder: 'server.example.com',
      required: true,
    ),
    'port': FieldConfig(
      label: 'Port',
      type: FieldType.text,
      placeholder: 'Default',
      required: false,
      hint: 'Leave blank for the default (SFTP 22, FTP 21, implicit FTPS 990)',
    ),
    'privateKeyPath': FieldConfig(
      label: 'Private Key File (Optional)',
      type: FieldType.filePath,
      placeholder: 'For key-based login',
      required: false,
      hint: 'OpenSSH or PEM format. Convert PuTTY .ppk keys with PuTTYgen first.',
    ),
    'passphrase': FieldConfig(
      label: 'Key Passphrase',
      type: FieldType.password,
      placeholder: 'Only if the key file has one',
      required: false,
    ),
    'ftpSecurity': FieldConfig(
      label: 'Encryption',
      type: FieldType.choice,
      placeholder: '',
      required: true,
      choices: {
        'explicit': 'FTPS, explicit TLS (recommended)',
        'implicit': 'FTPS, implicit TLS',
        'plain': 'Plain FTP, not encrypted',
      },
      choiceWarnings: {
        'plain': 'Your password and files are sent unencrypted and can be read by others on the network. '
            'Use it only if the server offers nothing else.',
      },
    ),
    'remotePath': FieldConfig(
      label: 'Remote Folder (Optional)',
      type: FieldType.text,
      placeholder: '/var/www',
      required: false,
      hint: 'Leave blank to open the login folder',
    ),
  };
}
