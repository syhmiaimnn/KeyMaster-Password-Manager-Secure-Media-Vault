// ML Kit and dart:ui have constructors that may or may not be const (the
// packages decide, and it can change between versions). Plain constructor
// calls always compile, so the const lints are switched off here.
// ignore_for_file: prefer_const_constructors, prefer_const_literals_to_create_immutables

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:path_provider/path_provider.dart';

import 'media_vault_service.dart';
import 'redaction_rules.dart';
import 'shield_planner.dart';

/// Something went wrong while making the covered copy. [message] is written
/// for the user.
class ShieldException implements Exception {
  const ShieldException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// What was found in one photo. It holds places in the photo, never the words
/// that were read.
class ShieldAnalysis {
  const ShieldAnalysis({
    required this.faces,
    required this.found,
    required this.lines,
    this.textProblem,
    this.faceProblem,
  });

  /// Faces, as boxes in photo pixels.
  final List<ShieldBox> faces;

  /// ID and card numbers, passport lines, plates and addresses.
  final List<ShieldBox> found;

  /// Every line of text that was read (kind [ShieldKind.manual]). The user can
  /// tap one to cover it when the rules missed it.
  final List<ShieldBox> lines;

  /// Why the text (or the faces) could not be checked, or null when it worked.
  final String? textProblem;
  final String? faceProblem;

  bool get isEmpty => faces.isEmpty && found.isEmpty;

  /// A short technical line about what failed (never any content of the
  /// photo), so the user can send it when something does not work. Null when
  /// both detectors worked.
  String? get technicalDetail {
    final parts = <String>[
      if (faceProblem != null) 'faces: $faceProblem',
      if (textProblem != null) 'text: $textProblem',
    ];
    if (parts.isEmpty) return null;
    final joined = parts.join(' | ');
    return joined.length > 240 ? '${joined.substring(0, 240)}...' : joined;
  }
}

/// Finds faces and private text in a photo and makes the covered copy.
///
/// Everything happens on this phone. The photo is only written to a temporary
/// file for as long as the detectors need it (ML Kit reads files), and that
/// file is deleted straight afterwards.
class ShareShieldService {
  static const String _folderName = 'keymaster_shield';

  // The same size limit that KeyMaster uses when it saves a photo.
  static const int _photoSize = 2048;

  /// Decodes a JPEG or PNG into a picture. The caller disposes it.
  Future<ui.Image> decode(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodec(bytes);
    try {
      final frame = await codec.getNextFrame();
      return frame.image;
    } finally {
      codec.dispose();
    }
  }

  /// The pixels of [image]: four bytes (red, green, blue, alpha) each.
  Future<Uint8List> pixelsOf(ui.Image image) async {
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) {
      throw const ShieldException('The pixels of this photo could not be read.');
    }
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  /// Looks for faces and for private text in [jpeg] (a clean, upright copy).
  /// A failure of one detector does not stop the other: the reason is kept in
  /// the answer, so the screen can say what could not be checked.
  Future<ShieldAnalysis> analyse(Uint8List jpeg) async {
    final faces = <ShieldBox>[];
    final found = <ShieldBox>[];
    final lines = <ShieldBox>[];
    String? textProblem;
    String? faceProblem;

    final file = await _sourceFile();
    try {
      await file.writeAsBytes(jpeg, flush: true);
      final input = InputImage.fromFilePath(file.path);

      // 1. Text.
      final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
      try {
        final result = await recognizer.processImage(input);
        final rows = <TextRow>[];
        for (final block in result.blocks) {
          for (final line in block.lines) {
            final pieces = <TextPiece>[
              for (final element in line.elements)
                TextPiece(
                  element.text,
                  element.boundingBox.left,
                  element.boundingBox.top,
                  element.boundingBox.right,
                  element.boundingBox.bottom,
                ),
            ];
            if (pieces.isEmpty) continue;
            rows.add(TextRow(pieces));
            lines.add(
              ShieldBox(
                kind: ShieldKind.manual,
                left: line.boundingBox.left,
                top: line.boundingBox.top,
                right: line.boundingBox.right,
                bottom: line.boundingBox.bottom,
                row: rows.length - 1,
              ),
            );
          }
        }
        found.addAll(RedactionRules.findText(rows));
      } catch (e) {
        textProblem = '$e';
      } finally {
        await recognizer.close();
      }

      // 2. Faces. A small minimum size finds faces in the background too.
      final detector = FaceDetector(
        options: FaceDetectorOptions(
          performanceMode: FaceDetectorMode.accurate,
          minFaceSize: 0.04,
        ),
      );
      try {
        final detected = await detector.processImage(input);
        for (final face in detected) {
          final box = face.boundingBox;
          faces.add(
            ShieldBox(
              kind: ShieldKind.face,
              left: box.left,
              top: box.top,
              right: box.right,
              bottom: box.bottom,
            ),
          );
        }
      } catch (e) {
        faceProblem = '$e';
      } finally {
        await detector.close();
      }
    } finally {
      await clearTemporaryFiles();
    }

    return ShieldAnalysis(
      faces: faces,
      found: found,
      lines: lines,
      textProblem: textProblem,
      faceProblem: faceProblem,
    );
  }

  /// Paints [rects] over [source], saves the result as a JPEG without hidden
  /// data, and checks that the copy is clean. Throws [ShieldException] when
  /// it cannot be done.
  Future<Uint8List> exportCovered({
    required ui.Image source,
    required List<PlannedRect> rects,
    required MediaVaultService media,
  }) async {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawImage(source, ui.Offset.zero, ui.Paint());
    final paint = ui.Paint()
      ..isAntiAlias = false
      ..style = ui.PaintingStyle.fill;
    for (final rect in rects) {
      paint.color = ui.Color(rect.argb);
      canvas.drawRect(
        ui.Rect.fromLTRB(
          rect.left.toDouble(),
          rect.top.toDouble(),
          rect.right.toDouble(),
          rect.bottom.toDouble(),
        ),
        paint,
      );
    }
    final picture = recorder.endRecording();

    ByteData? png;
    try {
      final covered = await picture.toImage(source.width, source.height);
      try {
        png = await covered.toByteData(format: ui.ImageByteFormat.png);
      } finally {
        covered.dispose();
      }
    } finally {
      picture.dispose();
    }
    if (png == null) {
      throw const ShieldException('The covered copy could not be made.');
    }

    final jpeg = await FlutterImageCompress.compressWithList(
      png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
      minWidth: _photoSize,
      minHeight: _photoSize,
      quality: 90,
      format: CompressFormat.jpeg,
      keepExif: false,
      autoCorrectionAngle: true,
    );
    if (jpeg.isEmpty) {
      throw const ShieldException('The covered copy could not be saved as a photo.');
    }

    final check = await media.analyze(jpeg);
    if (!check.isClean) {
      throw const ShieldException(
        'Hidden data could not be fully removed from the covered copy, so it was not shared.',
      );
    }
    return jpeg;
  }

  // ---------------------------------------------------------------
  // Clean-up
  // ---------------------------------------------------------------

  Future<File> _sourceFile() async {
    final cache = await getTemporaryDirectory();
    final folder = Directory('${cache.path}${Platform.pathSeparator}$_folderName');
    await folder.create(recursive: true);
    return File('${folder.path}${Platform.pathSeparator}source.jpg');
  }

  /// Deletes the temporary copy used for reading the photo. Safe to call at
  /// any time.
  static Future<void> clearTemporaryFiles() async {
    try {
      final cache = await getTemporaryDirectory();
      final folder = Directory('${cache.path}${Platform.pathSeparator}$_folderName');
      if (await folder.exists()) await folder.delete(recursive: true);
    } catch (_) {
      // Best effort. The file is in the app's private cache folder.
    }
  }
}
