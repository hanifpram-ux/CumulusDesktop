import '../servers/protocol_info.dart';
import '../servers/server_config.dart';
import 's3_client.dart';
import 'storage_client.dart';
import 'webdav_client.dart';

/// Port of createStorageClient(config) in storage-client.js.
StorageClient createStorageClient(ServerConfig config) {
  if (config.protocol == StorageProtocol.webdav) {
    return WebDavClient(config);
  }
  return S3Client(config);
}
