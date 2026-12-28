class SessionExpired implements Exception {}

abstract interface class SessionService {
  bool get configured;
  bool get persistent;
  Future<bool> restore();
  Future<void> signIn(String email, String password);
  Future<void> signOut();
}
