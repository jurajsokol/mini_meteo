import 'package:flutter_secure_storage/flutter_secure_storage.dart';

abstract interface class StringStore {
  Future<String?> read();
  Future<void> save(String? value);
}

class SecureStringStore implements StringStore {
  const SecureStringStore(this.storage, this.key);
  final FlutterSecureStorage storage;
  final String key;

  @override
  Future<String?> read() => storage.read(key: key);

  @override
  Future<void> save(String? value) => value == null
      ? storage.delete(key: key)
      : storage.write(key: key, value: value);
}
