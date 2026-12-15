import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:google_mlkit_document_scanner/google_mlkit_document_scanner.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'capture_files.dart';
import 'capture_source.dart';

/// Most pages the document scanner takes in one session.
const int scannerPageLimit = 5;

/// Android capture (#13): ML Kit document scanner first, then camera,
/// gallery and file picker.
class AndroidCaptureSource implements CaptureSource {
  new({ImagePicker? imagePicker}) : _imagePicker = imagePicker ?? ImagePicker();

  final ImagePicker _imagePicker;

  static const _scan = CaptureOption(
    action: CaptureAction.scan,
    label: 'Scan receipt',
    icon: Icons.document_scanner_outlined,
  );

  @override
  List<CaptureOption> get options => const [
    _scan,
    CaptureOption(
      action: CaptureAction.camera,
      label: 'Take photo',
      icon: Icons.photo_camera_outlined,
    ),
    CaptureOption(
      action: CaptureAction.gallery,
      label: 'Choose from gallery',
      icon: Icons.photo_library_outlined,
    ),
    CaptureOption(
      action: CaptureAction.files,
      label: 'Choose file',
      icon: Icons.attach_file,
    ),
  ];

  @override
  bool get supportsDrop => false;

  @override
  CaptureOption get retakeOption => _scan;

  @override
  Future<List<CapturedFile>> pick(CaptureAction action) => switch (action) {
    CaptureAction.scan => _scanDocument(),
    CaptureAction.camera => _takePhoto(),
    CaptureAction.gallery => _chooseFromGallery(),
    CaptureAction.files => _chooseFiles(),
  };

  Future<List<CapturedFile>> _scanDocument() async {
    final scanner = DocumentScanner(
      options: DocumentScannerOptions(
        pageLimit: scannerPageLimit,
        isGalleryImport: true,
      ),
    );
    final DocumentScanningResult result;
    try {
      result = await scanner.scanDocument();
    } on PlatformException catch (e) {
      if (e.message?.toLowerCase().contains('cancel') ?? false) return const [];
      // No Google Play services, or the scanner module could not start.
      debugPrint('Document scanner unavailable, using camera: $e');
      return await _takePhoto();
    } on MissingPluginException catch (e) {
      debugPrint('Document scanner unavailable, using camera: $e');
      return await _takePhoto();
    } finally {
      unawaited(scanner.close().catchError((Object _) {}));
    }

    final pages = <CapturedFile>[];
    for (final path in result.images ?? const <String>[]) {
      final bytes = await File(path).readAsBytes();
      pages.add(
        CapturedFile(name: 'scan_${pages.length + 1}.jpg', bytes: bytes),
      );
    }
    return pages;
  }

  Future<List<CapturedFile>> _takePhoto() async {
    final photo = await _imagePicker.pickImage(source: ImageSource.camera);
    if (photo == null) return const [];
    return [await capturedFromXFile(photo)];
  }

  Future<List<CapturedFile>> _chooseFromGallery() async {
    final images = await _imagePicker.pickMultiImage();
    return [for (final image in images) await capturedFromXFile(image)];
  }

  Future<List<CapturedFile>> _chooseFiles() => pickCaptureFiles();
}
