import 'protocol_info.dart';

/// A saved storage server. Mirrors the server object shape from server-manager.js:
/// common fields (id/name/protocol/timestamps/customDomain) plus a bag of
/// protocol-specific fields (accessKeyId, secretAccessKey, bucket, region, endpoint,
/// accountId, serverUrl, username, password, basePath) stored generically so the
/// dynamic per-protocol form doesn't need a subclass per protocol.
class ServerConfig {
  ServerConfig({
    required this.id,
    required this.name,
    required this.protocol,
    required this.createdAt,
    required this.updatedAt,
    this.customDomain = '',
    Map<String, String>? fields,
  }) : fields = fields ?? {};

  final String id;
  final String name;
  final StorageProtocol protocol;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String customDomain;

  /// Protocol-specific values keyed by field name (see ProtocolRegistry.fieldConfig).
  final Map<String, String> fields;

  String field(String key) => fields[key] ?? '';

  ServerConfig copyWith({
    String? name,
    StorageProtocol? protocol,
    DateTime? updatedAt,
    String? customDomain,
    Map<String, String>? fields,
  }) {
    return ServerConfig(
      id: id,
      name: name ?? this.name,
      protocol: protocol ?? this.protocol,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      customDomain: customDomain ?? this.customDomain,
      fields: fields ?? this.fields,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'protocol': protocol.id,
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
      'customDomain': customDomain,
      ...fields,
    };
  }

  factory ServerConfig.fromJson(Map<String, dynamic> json) {
    final protocol = StorageProtocol.fromId(json['protocol'] as String? ?? '');
    final knownKeys = {'id', 'name', 'protocol', 'createdAt', 'updatedAt', 'customDomain'};
    final extraFields = <String, String>{
      for (final entry in json.entries)
        if (!knownKeys.contains(entry.key) && entry.value != null)
          entry.key: entry.value.toString(),
    };
    return ServerConfig(
      id: json['id'] as String,
      name: json['name'] as String? ?? '',
      protocol: protocol,
      createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ?? DateTime.now(),
      updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? '') ?? DateTime.now(),
      customDomain: json['customDomain'] as String? ?? '',
      fields: extraFields,
    );
  }
}
