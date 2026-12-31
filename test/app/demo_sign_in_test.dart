import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/demo_sign_in.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/services/api_exception.dart';

class _Auth implements AuthRepository {
  _Auth({required this.tokenWorks});
  final bool tokenWorks;
  final calls = <String>[];

  @override
  Future<void> loginWithToken({
    required String baseUrl,
    required bool isHosted,
    required String token,
  }) async {
    calls.add('token');
    if (!tokenWorks) throw const ServerException(403, 'Invalid token');
  }

  @override
  Future<void> login({
    required String baseUrl,
    required bool isHosted,
    required String email,
    required String password,
    String? oneTimePassword,
    String? secret,
    String? turnstileToken,
  }) async => calls.add('$baseUrl $email');

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  test('the demo signs in with its token', () async {
    final auth = _Auth(tokenWorks: true);
    await signInToDemo(auth);
    expect(auth.calls, ['token']);
  });

  test('a replaced token falls back to the public login', () async {
    final auth = _Auth(tokenWorks: false);
    await signInToDemo(auth);
    expect(auth.calls, [
      'token',
      'https://demo.invoiceninja.com demo@invoiceninja.com',
    ]);
  });
}
