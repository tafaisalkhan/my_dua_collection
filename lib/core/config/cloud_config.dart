class CloudConfig {
  static const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const supabasePublishableKey = String.fromEnvironment(
    'SUPABASE_PUBLISHABLE_KEY',
  );
  static const googleWebClientId = String.fromEnvironment(
    'GOOGLE_WEB_CLIENT_ID',
  );
  static const googleIosClientId = String.fromEnvironment(
    'GOOGLE_IOS_CLIENT_ID',
  );
  static const _cloudBackupTestBypass = bool.fromEnvironment(
    'CLOUD_BACKUP_TEST_BYPASS',
  );

  static bool get hasSupabase =>
      supabaseUrl.isNotEmpty && supabasePublishableKey.isNotEmpty;
  static bool get hasGoogle => hasSupabase && googleWebClientId.isNotEmpty;
  static bool get cloudBackupTestBypass => _cloudBackupTestBypass;
}
