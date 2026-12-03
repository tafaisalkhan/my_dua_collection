import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'app.dart';
import 'core/ads/ad_service.dart';
import 'core/config/cloud_config.dart';
import 'core/services/backup_service.dart';
import 'core/services/cloud_backup_scheduler.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<void> bootstrap() async {
  runZonedGuarded<Future<void>>(
    () async {
      WidgetsFlutterBinding.ensureInitialized();
      await BackupService.applyPendingRestoreIfAny();

      if (CloudConfig.hasSupabase) {
        await Supabase.initialize(
          url: CloudConfig.supabaseUrl,
          publishableKey: CloudConfig.supabasePublishableKey,
        );
      }

      await scheduleFavoriteDuaMidnightBackup();

      FlutterError.onError = (FlutterErrorDetails details) {
        FlutterError.presentError(details);
        debugPrint(
          'FlutterError caught in bootstrap: ${details.exception}\n${details.stack}',
        );
      };

      PlatformDispatcher.instance.onError = (error, stack) {
        debugPrint(
          'PlatformDispatcher error caught in bootstrap: $error\n$stack',
        );
        return true;
      };

      try {
        await SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.portraitUp,
        ]);
      } catch (e) {
        debugPrint('Orientation setup error: $e');
      }

      runApp(const ProviderScope(child: FavoriteDuaApp()));
      unawaited(_initializeAds());
    },
    (error, stack) {
      debugPrint('Uncaught async error in bootstrap: $error\n$stack');
    },
  );
}

Future<void> _initializeAds() async {
  try {
    await AdService.instance.initialize();
  } catch (e) {
    debugPrint('AdService initialization error (continuing startup): $e');
  }
}
