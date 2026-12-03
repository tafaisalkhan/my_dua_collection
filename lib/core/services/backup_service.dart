import 'dart:async';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:drift/drift.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../database/app_database.dart';
import '../constants/storage_constants.dart';

class BackupService {
  static const _pendingRestoreKey = 'favorite_dua_pending_restore_path';

  final Ref ref;

  BackupService(this.ref);

  /// Exports the database and attachments as a local `.bin` backup file.
  Future<File?> exportBackup() async {
    return _exportArchive(extension: 'bin', useZip: false);
  }

  /// Exports the database and attachments as a ZIP for cloud storage only.
  Future<File?> exportCloudZip() async {
    return _exportArchive(extension: 'zip', useZip: true);
  }

  Future<File?> _exportArchive({
    required String extension,
    required bool useZip,
  }) async {
    try {
      // Flush committed WAL pages into the main database before reading files.
      // This prevents a cloud/local backup from capturing an incomplete live
      // SQLite snapshot.
      await ref
          .read(appDatabaseProvider)
          .customStatement('PRAGMA wal_checkpoint(FULL)');
      final docDir = await getApplicationDocumentsDirectory();
      final rootDir = Directory(p.join(docDir.path, StorageConstants.root));

      if (!rootDir.existsSync()) {
        debugPrint('Backup error: Root directory does not exist');
        return null;
      }

      final archive = Archive();
      final files = rootDir.listSync(recursive: true);

      for (final entity in files) {
        if (entity is File) {
          final relativePath = p.relative(entity.path, from: docDir.path);
          final bytes = await entity.readAsBytes();
          archive.addFile(ArchiveFile(relativePath, bytes.length, bytes));
        }
      }

      final backupBytes = useZip
          ? ZipEncoder().encode(archive)
          : TarEncoder().encode(archive);

      final tempDir = await getTemporaryDirectory();
      final timestamp = DateTime.now()
          .toIso8601String()
          .replaceAll(':', '-')
          .replaceAll('.', '-');
      final backupFile = File(
        p.join(tempDir.path, 'favorite_dua_backup_$timestamp.$extension'),
      );

      await backupFile.writeAsBytes(backupBytes);
      return backupFile;
    } catch (e, st) {
      debugPrint('Backup export error: $e\n$st');
      rethrow;
    }
  }

  /// Saves the backup file directly to the user-accessible public Downloads folder.
  Future<File?> saveBackupToDownloads() async {
    final backupFile = await exportBackup();
    if (backupFile == null) return null;

    Directory? targetDir;
    if (Platform.isAndroid) {
      final pubDownload = Directory('/storage/emulated/0/Download');
      if (pubDownload.existsSync()) {
        targetDir = pubDownload;
      }
    }
    targetDir ??=
        await getDownloadsDirectory() ?? await getExternalStorageDirectory();
    if (targetDir == null) return backupFile;

    final fileName = p.basename(backupFile.path);
    final destFile = File(p.join(targetDir.path, fileName));
    await backupFile.copy(destFile.path);
    return destFile;
  }

  /// Exports and triggers the system share dialog for the backup file.
  Future<bool> shareBackup() async {
    final file = await saveBackupToDownloads() ?? await exportBackup();
    if (file == null || !file.existsSync()) return false;
    final result = await Share.shareXFiles([
      XFile(file.path, mimeType: 'application/octet-stream'),
    ], text: 'Favorite Dua Backup (Database & Voice Audio)');
    return result.status == ShareResultStatus.success;
  }

  /// Prompts the user for a local `.bin` backup and restores its contents.
  Future<bool> restoreBackupFromFile() async {
    try {
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['bin'],
      );

      if (picked.isEmpty) return false;
      final selectedPath = picked.first.path;
      if (selectedPath == null) return false;

      final backupFile = File(selectedPath);
      if (!backupFile.existsSync()) return false;

      final bytes = await backupFile.readAsBytes();
      return restoreBackupBytes(
        bytes,
        sourceLabel: 'local backup',
        isZip: false,
      );
    } catch (e, st) {
      debugPrint('Backup restore error: $e\n$st');
      rethrow;
    }
  }

  Future<bool> restoreBackupBytes(
    List<int> bytes, {
    ValueChanged<String>? onProgress,
    String sourceLabel = 'cloud ZIP',
    bool isZip = true,
  }) async {
    try {
      onProgress?.call('Validating $sourceLabel…');
      final archive = isZip
          ? ZipDecoder().decodeBytes(bytes, verify: true)
          : TarDecoder().decodeBytes(bytes);

      if (archive.isEmpty) {
        throw Exception('Selected backup file is empty or invalid.');
      }

      final docDir = await getApplicationDocumentsDirectory();
      final staging = Directory(
        p.join(
          docDir.path,
          '.favorite_dua_restore_${DateTime.now().microsecondsSinceEpoch}',
        ),
      );
      await staging.create(recursive: true);

      onProgress?.call('Extracting database and attachments…');
      for (final file in archive) {
        final filename = p.normalize(file.name.replaceAll('\\', '/'));
        if (p.isAbsolute(filename) ||
            filename.startsWith('..') ||
            !filename.startsWith('${StorageConstants.root}/')) {
          throw const FormatException('Backup contains an unsafe file path.');
        }
        if (file.isFile) {
          final data = file.content as List<int>;
          final outFile = File(p.join(staging.path, filename));
          await outFile.parent.create(recursive: true);
          await outFile.writeAsBytes(data);
        } else {
          await Directory(
            p.join(staging.path, filename),
          ).create(recursive: true);
        }
      }

      final stagedRoot = Directory(p.join(staging.path, StorageConstants.root));
      final stagedDatabase = File(
        p.join(
          stagedRoot.path,
          StorageConstants.database,
          'favorite_dua.sqlite',
        ),
      );
      if (!stagedDatabase.existsSync() || stagedDatabase.lengthSync() == 0) {
        throw const FormatException('Backup database is missing or empty.');
      }

      onProgress?.call('Preparing restore for the next app start…');
      final preferences = await SharedPreferences.getInstance();
      final previousPath = preferences.getString(_pendingRestoreKey);
      if (previousPath != null && previousPath != staging.path) {
        final previous = Directory(previousPath);
        if (previous.existsSync() &&
            p.dirname(p.normalize(previous.path)) == p.normalize(docDir.path) &&
            p.basename(previous.path).startsWith('.favorite_dua_restore_')) {
          await previous.delete(recursive: true);
        }
      }
      await preferences.setString(_pendingRestoreKey, staging.path);
      return true;
    } catch (e, st) {
      debugPrint('Backup restore error: $e\n$st');
      rethrow;
    }
  }

  /// Applies a validated restore before any database provider is created.
  static Future<bool> applyPendingRestoreIfAny() async {
    final preferences = await SharedPreferences.getInstance();
    final pendingPath = preferences.getString(_pendingRestoreKey);
    if (pendingPath == null) return false;

    final docDir = await getApplicationDocumentsDirectory();
    final normalizedPending = p.normalize(pendingPath);
    if (p.dirname(normalizedPending) != p.normalize(docDir.path) ||
        !p.basename(normalizedPending).startsWith('.favorite_dua_restore_')) {
      await preferences.remove(_pendingRestoreKey);
      throw const FormatException('Pending restore path is invalid.');
    }

    final staging = Directory(normalizedPending);
    final stagedRoot = Directory(p.join(staging.path, StorageConstants.root));
    final stagedDatabase = File(
      p.join(stagedRoot.path, StorageConstants.database, 'favorite_dua.sqlite'),
    );
    if (!stagedDatabase.existsSync() || stagedDatabase.lengthSync() == 0) {
      await preferences.remove(_pendingRestoreKey);
      throw const FormatException('Pending restore database is missing.');
    }

    final root = Directory(p.join(docDir.path, StorageConstants.root));
    final safety = Directory('${root.path}.before_restore');
    if (safety.existsSync()) await safety.delete(recursive: true);
    if (root.existsSync()) await root.rename(safety.path);
    try {
      await stagedRoot.rename(root.path);
      await preferences.remove(_pendingRestoreKey);
      if (staging.existsSync()) await staging.delete(recursive: true);
      return true;
    } catch (_) {
      if (root.existsSync()) await root.delete(recursive: true);
      if (safety.existsSync()) await safety.rename(root.path);
      rethrow;
    }
  }

  /// Fixes absolute file paths stored in database to match the new phone's application documents path.
  Future<void> _reanchorDevicePaths(
    String sqlitePath,
    String newDocPath,
  ) async {
    try {
      final db = ref.read(appDatabaseProvider);

      // Update Duas image paths
      final allDuas = await db.select(db.duas).get();
      for (final dua in allDuas) {
        if (dua.imagePath != null &&
            dua.imagePath!.contains('/${StorageConstants.root}/')) {
          final relPath = dua.imagePath!.substring(
            dua.imagePath!.indexOf('/${StorageConstants.root}/') + 1,
          );
          final newPath = p.join(newDocPath, relPath);
          await (db.update(db.duas)..where((t) => t.id.equals(dua.id))).write(
            DuasCompanion(imagePath: Value(newPath)),
          );
        }
      }

      // Update Dua Attachments
      final allAttachments = await db.select(db.duaAttachments).get();
      for (final att in allAttachments) {
        if (att.value.contains('/${StorageConstants.root}/')) {
          final relPath = att.value.substring(
            att.value.indexOf('/${StorageConstants.root}/') + 1,
          );
          final newPath = p.join(newDocPath, relPath);
          await (db.update(db.duaAttachments)
                ..where((t) => t.id.equals(att.id)))
              .write(DuaAttachmentsCompanion(value: Value(newPath)));
        }
      }

      // Update Recordings
      final allRecordings = await db.select(db.recordings).get();
      for (final rec in allRecordings) {
        if (rec.audioPath.contains('/${StorageConstants.root}/')) {
          final relPath = rec.audioPath.substring(
            rec.audioPath.indexOf('/${StorageConstants.root}/') + 1,
          );
          final newPath = p.join(newDocPath, relPath);
          await (db.update(db.recordings)..where((t) => t.id.equals(rec.id)))
              .write(RecordingsCompanion(audioPath: Value(newPath)));
        }
      }
    } catch (e) {
      debugPrint('Error re-anchoring database device paths: $e');
    }
  }
}

final backupServiceProvider = Provider<BackupService>((ref) {
  return BackupService(ref);
});
