import 'dart:io';
import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:workmanager/workmanager.dart';

import '../../features/backup/data/cloud_backup_service.dart';
import '../config/cloud_config.dart';

const _taskName = 'favorite_dua_midnight_cloud_backup';

@pragma('vm:entry-point')
void favoriteDuaCloudBackupDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    if (task != _taskName) return true;
    WidgetsFlutterBinding.ensureInitialized();
    DartPluginRegistrant.ensureInitialized();
    if (!CloudConfig.hasSupabase) return true;
    try {
      await Supabase.initialize(
        url: CloudConfig.supabaseUrl,
        publishableKey: CloudConfig.supabasePublishableKey,
      );
      final container = ProviderContainer();
      try {
        await container
            .read(favoriteDuaCloudBackupProvider)
            .automaticUploadIfDue();
      } finally {
        container.dispose();
      }
      return true;
    } catch (_) {
      return false;
    }
  });
}

Future<void> scheduleFavoriteDuaMidnightBackup() async {
  if (!Platform.isAndroid) return;
  await Workmanager().initialize(favoriteDuaCloudBackupDispatcher);
  final now = DateTime.now();
  final nextMidnight = DateTime(now.year, now.month, now.day + 1);
  await Workmanager().registerPeriodicTask(
    _taskName,
    _taskName,
    frequency: const Duration(days: 1),
    initialDelay: nextMidnight.difference(now),
    constraints: Constraints(networkType: NetworkType.connected),
    existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
  );
}
