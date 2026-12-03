import 'dart:io';

import 'package:google_sign_in/google_sign_in.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/cloud_config.dart';

class AuthRepository {
  AuthRepository._();
  static final instance = AuthRepository._();

  bool _googleInitialized = false;
  SupabaseClient? get _client =>
      CloudConfig.hasSupabase ? Supabase.instance.client : null;

  User? get currentUser => _client?.auth.currentUser;
  bool get isConfigured => CloudConfig.hasGoogle;

  Stream<User?> authStateChanges() async* {
    final client = _client;
    if (client == null) {
      yield null;
      return;
    }
    yield client.auth.currentUser;
    yield* client.auth.onAuthStateChange.map((event) => event.session?.user);
  }

  Future<User> signInWithGoogle() async {
    final client = _client;
    if (client == null || !CloudConfig.hasGoogle) {
      throw const AuthException('Google sign-in is not configured.');
    }
    final google = GoogleSignIn.instance;
    if (!_googleInitialized) {
      await google.initialize(
        serverClientId: CloudConfig.googleWebClientId,
        clientId: Platform.isIOS && CloudConfig.googleIosClientId.isNotEmpty
            ? CloudConfig.googleIosClientId
            : null,
      );
      _googleInitialized = true;
    }
    final account = await _authenticateWithReauthRecovery(google);
    const scopes = ['email', 'profile'];
    final authorization =
        await account.authorizationClient.authorizationForScopes(scopes) ??
        await account.authorizationClient.authorizeScopes(scopes);
    final idToken = account.authentication.idToken;
    if (idToken == null) throw const AuthException('No Google ID token.');
    final response = await client.auth.signInWithIdToken(
      provider: OAuthProvider.google,
      idToken: idToken,
      accessToken: authorization.accessToken,
    );
    if (response.user == null) {
      throw const AuthException('Supabase did not create a session.');
    }
    return response.user!;
  }

  Future<GoogleSignInAccount> _authenticateWithReauthRecovery(
    GoogleSignIn google,
  ) async {
    try {
      return await google.authenticate();
    } on GoogleSignInException catch (error) {
      final isStaleReauth =
          error.code == GoogleSignInExceptionCode.canceled &&
          (error.description?.contains('Account reauth failed') ?? false);
      if (!isStaleReauth) rethrow;

      // Credential Manager can retain a broken account relationship after an
      // earlier failed attempt. Clear only Google's local session and retry
      // once; Supabase has not created a session at this point.
      await google.signOut();
      return google.authenticate();
    }
  }

  Future<void> signOut() async {
    final client = _client;
    if (client == null) return;
    await client.auth.signOut();
    if (_googleInitialized) await GoogleSignIn.instance.signOut();
  }
}
