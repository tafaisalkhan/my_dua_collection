import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/auth/auth_repository.dart';
import '../../../core/config/cloud_config.dart';
import '../../../core/services/backup_service.dart';
import '../../subscription/domain/cloud_plus_service.dart';

class FavoriteDuaCloudBackupService {
  FavoriteDuaCloudBackupService(this.ref);
  static const bucket = 'user-backups';
  static const appId = 'favorite_dua';
  final Ref ref;
  SupabaseClient get _client {
    if (!CloudConfig.hasSupabase)
      throw StateError('Cloud backup is not configured for this build.');
    return Supabase.instance.client;
  }

  String _initializedKey(String userId) =>
      'cloud_backup_initialized_${userId}_$appId';

  Future<String> upload() async {
    final user = AuthRepository.instance.currentUser;
    if (user == null) throw StateError('Sign in with Google first.');
    if (!(await CloudPlusService().entitlement()).active)
      throw StateError('An active monthly or yearly subscription is required.');
    final file = await ref.read(backupServiceProvider).exportCloudZip();
    if (file == null) throw StateError('There is no local data to back up.');
    final bytes = await file.readAsBytes();
    final path = '${user.id}/$appId/latest.zip';
    await _client.storage
        .from(bucket)
        .uploadBinary(
          path,
          bytes,
          fileOptions: const FileOptions(
            upsert: true,
            contentType: 'application/zip',
          ),
        );
    await _client.from('app_backups').upsert({
      'user_id': user.id,
      'app_id': appId,
      'storage_path': path,
      'size_bytes': bytes.length,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    }, onConflict: 'user_id,app_id');
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_initializedKey(user.id), true);
    return 'Cloud backup saved.';
  }

  Future<String> restore({ValueChanged<String>? onProgress}) async {
    onProgress?.call('Checking your cloud access…');
    final user = AuthRepository.instance.currentUser;
    if (user == null) throw StateError('Sign in with Google first.');
    if (!(await CloudPlusService().entitlement()).active)
      throw StateError('An active monthly or yearly subscription is required.');
    onProgress?.call('Downloading cloud ZIP…');
    final bytes = await _client.storage
        .from(bucket)
        .download('${user.id}/$appId/latest.zip')
        .timeout(const Duration(minutes: 2));
    await ref
        .read(backupServiceProvider)
        .restoreBackupBytes(
          bytes,
          onProgress: onProgress,
          sourceLabel: 'cloud ZIP',
          isZip: true,
        );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_initializedKey(user.id), true);
    return 'Restore is ready. Close and reopen the app to apply it safely.';
  }

  Future<String?> automaticUploadIfDue() async {
    final user = AuthRepository.instance.currentUser;
    if (user == null || !(await CloudPlusService().entitlement()).active)
      return null;
    final prefs = await SharedPreferences.getInstance();
    // A fresh install has no trustworthy local state yet. Never overwrite an
    // existing cloud backup until the user explicitly backs up or restores.
    if (prefs.getBool(_initializedKey(user.id)) != true) return null;
    final key = 'cloud_backup_last_auto_${user.id}_$appId';
    final last = DateTime.tryParse(prefs.getString(key) ?? '');
    final now = DateTime.now();
    final localLast = last?.toLocal();
    if (localLast != null &&
        localLast.year == now.year &&
        localLast.month == now.month &&
        localLast.day == now.day) {
      return null;
    }
    final result = await upload();
    await prefs.setString(key, DateTime.now().toUtc().toIso8601String());
    return result;
  }
}

final favoriteDuaCloudBackupProvider = Provider<FavoriteDuaCloudBackupService>(
  FavoriteDuaCloudBackupService.new,
);
