// photo_manager and ML Kit have constructors that may or may not be const
// (the packages decide, and it can change between versions). Plain
// constructor calls always compile, so the const lints are switched off here.
// ignore_for_file: prefer_const_constructors, prefer_const_literals_to_create_immutables

import 'dart:io';
import 'dart:typed_data';

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:path_provider/path_provider.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'key_tree.dart';
import 'media_vault_service.dart';
import 'photo_folder.dart';
import 'sanitization_preview_screen.dart' show importIntoVault;
import 'security_service.dart';
import 'sensitive_rules.dart';
import 'vault_item.dart';
import 'vault_store.dart';

/// Whether KeyMaster may look at the gallery.
enum FinderAccess {
  /// Every photo can be read.
  granted,

  /// Android 14 or newer, and the user chose "Select photos". Only those
  /// photos can be read.
  limited,

  /// No access.
  denied,
}

/// One photo in which something private seems to show.
///
/// It holds the kinds of document that were seen ("MyKad number"), never the
/// number or the words that were read.
class ScanHit {
  ScanHit(this.asset, this.kinds);

  final AssetEntity asset;
  final Set<SensitiveKind> kinds;

  String get id => asset.id;

  /// When the photo was taken or saved (as the gallery says).
  DateTime get when => asset.createDateTime;

  /// True when at least one match is a strong one.
  bool get hasStrongMatch => kinds.any((kind) => kind.strong);
}

/// How a scan ended.
class ScanSummary {
  const ScanSummary({
    required this.checked,
    required this.unreadable,
    this.firstError,
  });

  /// How many photos were looked at.
  final int checked;

  /// How many of them could not be read (damaged, or text reading failed).
  final int unreadable;

  /// Why the first unreadable photo failed (a short technical note, with no
  /// photo content in it), or null when nothing failed.
  final String? firstError;

  /// True when nothing at all could be read. Then "found nothing" would be
  /// misleading, so the screen says that the reading failed.
  bool get readingFailed => checked >= 3 && unreadable == checked;
}

/// How moving photos into the vault ended.
class MoveSummary {
  const MoveSummary({
    required this.verifiedIds,
    required this.failed,
    this.stoppedBecause,
  });

  /// Gallery ids of the photos whose vault copy was saved AND read back
  /// (decrypted) successfully. Only these may be deleted from the gallery.
  final List<String> verifiedIds;

  /// How many photos could not be moved. Their originals stay where they are.
  final int failed;

  /// Why the move stopped early, or null when it went through the whole list.
  final String? stoppedBecause;
}

/// Finds photos of ID cards, bank cards, passports and password screens in the
/// gallery, moves them into the vault and then asks Android to delete the
/// originals.
///
/// Everything happens on the phone:
///   * The gallery is only read. Nothing is changed until the user has seen
///     the list and agreed.
///   * Text is read with ML Kit on the phone. No photo and no text leaves it.
///   * The text is checked and thrown away. Only the kind of document is kept
///     in memory ("MyKad number"), and only until the screen is closed.
///   * A photo is moved with the normal import pipeline (hidden data removed,
///     result checked, encrypted). Then the encrypted copy is read back and
///     decrypted. Only when that works is the original offered for deletion.
///   * Android asks the user to confirm the deletion.
class PhotoFinderService {
  PhotoFinderService();

  /// The vault folder that receives the photos. It is made when it is missing.
  static const String folderName = 'ID Guard';

  static const int _pageSize = 40;
  static const String _tempFolderName = 'keymaster_finder';

  final SecurityService _security = SecurityService();

  /// The reason the first unreadable photo of the current scan failed.
  String? _firstError;

  void _noteError(String message) {
    if (_firstError != null) return;
    final oneLine = message.replaceAll(RegExp(r'\s+'), ' ').trim();
    _firstError =
        oneLine.length > 260 ? '${oneLine.substring(0, 260)}...' : oneLine;
  }

  /// False in the decoy vault and while the vault is locked. The finder works
  /// on the real vault only: in the decoy vault it could move real photos into
  /// the fake one and delete them from the gallery.
  bool get available => _security.isUnlocked && !_security.isDecoySession;

  // ---------------------------------------------------------------
  // Permission
  // ---------------------------------------------------------------

  /// Asks Android for access to the photos (if it was not given yet).
  Future<FinderAccess> requestAccess() async {
    _security.pauseAutoLock(); // the permission dialog covers the app
    try {
      final state = await PhotoManager.requestPermissionExtend();
      if (state == PermissionState.limited) return FinderAccess.limited;
      if (state.hasAccess) return FinderAccess.granted;
      return FinderAccess.denied;
    } catch (_) {
      return FinderAccess.denied;
    } finally {
      _security.resumeAutoLock();
    }
  }

  /// Opens the Android settings page of this app. The screen calls
  /// [endSettingsPause] when the user comes back.
  Future<void> openSettings() async {
    _security.pauseAutoLock();
    try {
      await PhotoManager.openSetting();
    } catch (_) {
      _security.resumeAutoLock();
    }
  }

  void endSettingsPause() => _security.resumeAutoLock();

  // ---------------------------------------------------------------
  // Scan
  // ---------------------------------------------------------------

  /// The album with all the photos, newest first.
  Future<AssetPathEntity?> _allPhotos() async {
    final albums = await PhotoManager.getAssetPathList(
      onlyAll: true,
      type: RequestType.image,
      filterOption: FilterOptionGroup(
        orders: <OrderOption>[
          OrderOption(type: OrderOptionType.createDate, asc: false),
        ],
      ),
    );
    if (albums.isEmpty) return null;
    return albums.first;
  }

  /// How many photos the gallery shows to KeyMaster.
  Future<int> countPhotos() async {
    final all = await _allPhotos();
    if (all == null) return 0;
    return all.assetCountAsync;
  }

  /// Reads the text of the newest [limit] photos (all of them when [limit] is
  /// 0) and calls [onHit] for each photo where something private seems to
  /// show. [shouldStop] is asked before every photo, so the user can stop.
  ///
  /// The scan also stops by itself when the vault locks.
  Future<ScanSummary> scan({
    required int limit,
    required void Function(int checked, int total) onProgress,
    required void Function(ScanHit hit) onHit,
    required bool Function() shouldStop,
  }) async {
    if (!available) return const ScanSummary(checked: 0, unreadable: 0);

    final all = await _allPhotos();
    if (all == null) return const ScanSummary(checked: 0, unreadable: 0);

    final inGallery = await all.assetCountAsync;
    final total = (limit <= 0 || limit > inGallery) ? inGallery : limit;
    if (total == 0) return const ScanSummary(checked: 0, unreadable: 0);

    _firstError = null;
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    final temp = await _tempFile();
    await _keepScreenOn(true);

    var checked = 0;
    var unreadable = 0;
    try {
      var page = 0;
      while (checked < total) {
        final assets = await all.getAssetListPaged(page: page, size: _pageSize);
        if (assets.isEmpty) break;
        page++;

        for (final asset in assets) {
          if (checked >= total) break;
          if (shouldStop() || !available) {
            return ScanSummary(
              checked: checked,
              unreadable: unreadable,
              firstError: _firstError,
            );
          }

          final kinds = await _read(recognizer, asset, temp);
          checked++;
          if (kinds == null) {
            unreadable++;
          } else if (kinds.isNotEmpty) {
            onHit(ScanHit(asset, kinds));
          }
          onProgress(checked, total);
        }
      }
      return ScanSummary(
        checked: checked,
        unreadable: unreadable,
        firstError: _firstError,
      );
    } finally {
      await recognizer.close();
      await clearTemporaryFiles();
      await _keepScreenOn(false);
    }
  }

  /// Reads one photo. Returns null when it could not be read.
  Future<Set<SensitiveKind>?> _read(
    TextRecognizer recognizer,
    AssetEntity asset,
    File temp,
  ) async {
    var stage = 'getting the photo';
    try {
      final bytes = await _photoBytes(asset);
      if (bytes == null) return null;

      // ML Kit reads a file. This copy is KeyMaster's own (in its private
      // cache folder) and is overwritten for every photo and deleted at the
      // end. KeyMaster never deletes a file that the gallery plugin gives it.
      stage = 'saving a scan copy';
      await temp.writeAsBytes(bytes);
      stage = 'reading the text';
      final result = await recognizer.processImage(
        InputImage.fromFilePath(temp.path),
      );

      // Only the kinds survive. The text goes out of scope here.
      return SensitiveRules.analyze(result.text);
    } catch (e) {
      _noteError('$stage: $e');
      return null;
    }
  }

  /// The picture to read: the full file when Android hands it over, and
  /// otherwise a large (2000 px) version of it. Null when neither works; the
  /// reason is then noted in [_firstError].
  Future<Uint8List?> _photoBytes(AssetEntity asset) async {
    String? problem;
    try {
      final full = await asset.originBytes;
      if (full != null && full.isNotEmpty) return full;
      problem = 'Android gave no data';
    } catch (e) {
      problem = '$e';
    }
    try {
      final large = await asset.thumbnailDataWithSize(
        ThumbnailSize(2000, 2000),
        quality: 90,
      );
      if (large != null && large.isNotEmpty) return large;
      _noteError('getting the photo: full file: $problem; '
          'large picture: Android gave no data');
    } catch (e) {
      _noteError('getting the photo: full file: $problem; large picture: $e');
    }
    return null;
  }

  /// A small picture of a found photo, for the list.
  Future<Uint8List?> thumbnail(ScanHit hit) {
    return hit.asset.thumbnailDataWithSize(ThumbnailSize(300, 300), quality: 75);
  }

  // ---------------------------------------------------------------
  // Move into the vault
  // ---------------------------------------------------------------

  /// Moves [hits] into the "ID Guard" folder, one by one. For each photo:
  ///   1. the normal import (hidden data removed, result checked, encrypted),
  ///   2. the saved copy is read back and decrypted, and checked.
  /// Only a photo that passes both is listed in [MoveSummary.verifiedIds].
  /// Nothing is deleted here.
  Future<MoveSummary> moveToVault(
    List<ScanHit> hits, {
    required void Function(int done, int total) onProgress,
    required bool Function() shouldStop,
  }) async {
    if (!available) {
      return const MoveSummary(
        verifiedIds: <String>[],
        failed: 0,
        stoppedBecause: 'The vault is locked.',
      );
    }

    final folder = await _destinationFolder();
    final media = MediaVaultService(importFolderId: folder.id);

    final verified = <String>[];
    var failed = 0;
    var done = 0;
    String? stopped;

    for (final hit in hits) {
      if (shouldStop()) {
        stopped = 'The move was stopped.';
        break;
      }
      if (!available) {
        stopped = 'The vault locked, so the move was stopped.';
        break;
      }

      VaultItem? saved;
      try {
        final bytes = await hit.asset.originBytes;
        if (bytes == null || bytes.isEmpty) {
          throw const MediaVaultException('The photo could not be read.');
        }
        final photo = await importIntoVault(media, bytes);
        saved = photo.item;
        await _verifyVaultCopy(media, photo.item);
        verified.add(hit.id);
      } catch (_) {
        failed++;
        // A copy that did not read back correctly is removed again. The
        // original stays in the gallery either way.
        if (saved != null) await _discardCopy(media, saved);
      }

      done++;
      onProgress(done, hits.length);
    }

    return MoveSummary(
      verifiedIds: verified,
      failed: failed,
      stoppedBecause: stopped,
    );
  }

  /// Finds the "ID Guard" folder, or makes it. It asks for the PIN when it is
  /// opened, because it will hold the most sensitive photos.
  Future<PhotoFolder> _destinationFolder() async {
    final store = VaultStore.instance;
    final wanted = folderName.toLowerCase();
    for (final folder in store.folders) {
      if (folder.name.trim().toLowerCase() == wanted) return folder;
    }
    final folder = KeyTree().newFolder(folderName, requiresPin: true, colorIndex: 3);
    await store.addFolder(folder);
    return folder;
  }

  /// Reads the saved photo back from the vault and decrypts it. This proves
  /// that the copy exists, that it can be opened with the vault's keys and
  /// that it is a picture.
  Future<void> _verifyVaultCopy(MediaVaultService media, VaultItem item) async {
    if (VaultStore.instance.byId(item.id) == null) {
      throw const MediaVaultException('The vault does not list the copy.');
    }
    final full = await media.readPhoto(item);
    final isJpeg =
        full.length > 3 && full[0] == 0xFF && full[1] == 0xD8 && full[2] == 0xFF;
    if (!isJpeg || full.length != item.sizeBytes) {
      throw const MediaVaultException('The saved copy did not read back correctly.');
    }
    final thumb = await media.readThumbnail(item);
    if (thumb.isEmpty) {
      throw const MediaVaultException('The preview did not read back correctly.');
    }
  }

  Future<void> _discardCopy(MediaVaultService media, VaultItem item) async {
    try {
      await VaultStore.instance.remove(item.id);
    } catch (_) {
      return; // still listed, so keep its files too
    }
    try {
      await media.deletePhotoFiles(item);
    } catch (_) {
      // Nothing more to do. The files are encrypted.
    }
  }

  // ---------------------------------------------------------------
  // Delete the originals
  // ---------------------------------------------------------------

  /// Asks Android to delete the photos with these gallery ids. Android shows
  /// its own confirmation. Returns the ids that were really deleted; the list
  /// is empty when the user said no or when the delete failed.
  ///
  /// Only pass ids from [MoveSummary.verifiedIds].
  Future<List<String>> deleteOriginals(List<String> ids) async {
    if (ids.isEmpty || !available) return <String>[];
    _security.pauseAutoLock(); // the Android dialog covers the app
    try {
      return await PhotoManager.editor.deleteWithIds(ids);
    } catch (_) {
      return <String>[];
    } finally {
      _security.resumeAutoLock();
      await _clearPluginCache();
    }
  }

  // ---------------------------------------------------------------
  // Clean-up
  // ---------------------------------------------------------------

  Future<File> _tempFile() async {
    final cache = await getTemporaryDirectory();
    final folder = Directory('${cache.path}${Platform.pathSeparator}$_tempFolderName');
    await folder.create(recursive: true);
    return File('${folder.path}${Platform.pathSeparator}scan.jpg');
  }

  /// Deletes KeyMaster's own scan copy and the copies the gallery plugin made.
  /// It never touches a photo in the gallery. Safe to call at any time.
  static Future<void> clearTemporaryFiles() async {
    try {
      final cache = await getTemporaryDirectory();
      final folder = Directory('${cache.path}${Platform.pathSeparator}$_tempFolderName');
      if (await folder.exists()) await folder.delete(recursive: true);
    } catch (_) {
      // Best effort. The folder is in the app's private cache.
    }
    await _clearPluginCache();
  }

  static Future<void> _clearPluginCache() async {
    try {
      await PhotoManager.clearFileCache();
    } catch (_) {
      // Best effort.
    }
  }

  Future<void> _keepScreenOn(bool on) async {
    try {
      if (on) {
        await WakelockPlus.enable();
      } else {
        await WakelockPlus.disable();
      }
    } catch (_) {
      // The scan works without it. The phone may just dim the screen.
    }
  }
}
