import '../servers/protocol_info.dart';
import '../servers/server_config.dart';
import 'ftp_client.dart';
import 's3_client.dart';
import 'sftp_client.dart';
import 'storage_client.dart';
import 'webdav_client.dart';

/// Port of createStorageClient(config) in storage-client.js.
StorageClient createStorageClient(ServerConfig config) {
  return switch (config.protocol) {
    StorageProtocol.webdav => WebDavClient(config),
    StorageProtocol.sftp => SftpStorageClient(config),
    StorageProtocol.ftp => FtpStorageClient(config),
    _ => S3Client(config),
  };
}
