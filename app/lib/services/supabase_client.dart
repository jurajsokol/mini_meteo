import 'dart:convert';
import 'dart:io';

import 'session_service.dart';
import 'string_store.dart';

typedef Json = Map<String, dynamic>;

abstract interface class AuthenticatedClient {
  int get generation;
  Future<dynamic> request(String path, [Json? body]);
}

class SupabaseClient implements SessionService, AuthenticatedClient {
  SupabaseClient({required this.url, required this.key, required this._store});
  final String url, key;
  final StringStore _store;
  @override
  int get generation => _generation;
  String? _refresh;

  int _generation = 0;
  @override
  bool persistent = false;

  Future<void> _save(String? value) async {
    persistent = false;
    try {
      await _store.save(value);
      persistent = value != null;
    } catch (_) {
      // A locked or unavailable keyring leaves the session in memory only.
    }
  }

  Future<void> _authenticate(String grant, Json body) async {
    final generation = _generation;
    final auth = await _request('/auth/v1/token?grant_type=$grant', body);
    if (generation != _generation) throw SessionExpired();
    _token = auth['access_token'] as String;
    _refresh = auth['refresh_token'] as String;
    await _save(_refresh);
  }

  @override
  Future<bool> restore() async {
    if (!configured) return false;
    try {
      _refresh = await _store.read();
    } catch (_) {
      return false;
    }
    if (_refresh == null) return false;
    await _renew();
    return true;
  }

  Future<void> _renew() async {
    _token = null;
    await _authenticate('refresh_token', {'refresh_token': _refresh});
  }

  @override
  Future<dynamic> request(String path, [Json? body]) async {
    final generation = _generation;
    try {
      return await _request(path, body);
    } on SessionExpired {
      if (generation != _generation || _refresh == null) rethrow;
      await _renew();
      if (generation != _generation) throw SessionExpired();
      return _request(path, body);
    }
  }

  @override
  bool get configured =>
      RegExp(r'^https://[a-z0-9]+\.supabase\.co$').hasMatch(url) &&
      key.startsWith('sb_publishable_');
  String? _token;

  Future<dynamic> _request(String path, [Map<String, dynamic>? body]) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.openUrl(
        body == null ? 'GET' : 'POST',
        Uri.parse('$url$path'),
      );
      req.followRedirects = false;
      req.headers.set('apikey', key);
      if (_token != null) req.headers.set('Authorization', 'Bearer $_token');
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.add(utf8.encode(jsonEncode(body)));
      }
      final response = await req.close().timeout(const Duration(seconds: 15));
      final text = await utf8.decoder
          .bind(response)
          .join()
          .timeout(const Duration(seconds: 10));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        if (response.statusCode == 401 ||
            (response.statusCode == 400 &&
                path.endsWith('grant_type=refresh_token'))) {
          throw SessionExpired();
        }
        throw const HttpException('Request failed');
      }
      return jsonDecode(text);
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<void> signIn(String email, String password) async {
    _token = null;
    await _authenticate('password', {'email': email, 'password': password});
  }

  @override
  Future<void> signOut() async {
    _generation++;
    _token = _refresh = null;
    await _save(null);
  }
}
