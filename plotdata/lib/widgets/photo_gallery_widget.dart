import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/photo_record.dart';
import '../services/file_service.dart';
import '../services/location_service.dart';
import 'photo_viewer_page.dart';

/// Decodes [src], applies EXIF orientation, re-encodes as JPEG to [dest].
/// Runs in an isolate via compute(); src and dest are plain file paths.
Future<void> _rotateAndSave((String src, String dest) args) async {
  final bytes = await File(args.$1).readAsBytes();
  final decoded = img.decodeImage(bytes);
  if (decoded == null) {
    await File(args.$1).copy(args.$2);
    return;
  }
  final fixed = img.bakeOrientation(decoded);
  await File(args.$2).writeAsBytes(img.encodeJpg(fixed, quality: 85));
}

/// Attempts to get the current GPS position, falling back to last known.
/// Returns null if location is unavailable or permission is denied.
Future<(double?, double?)> _getGps() => LocationService.currentCoordinates();

class PhotoGalleryWidget extends StatefulWidget {
  final List<PhotoRecord> photos;

  /// Which sub-folder a new image belongs in: 'records' for plant records,
  /// 'sites' for plot photos. New photos are saved to shared storage at
  /// `plotdata/photos/<project>/<storageSubDir>` when "All files access" is
  /// granted, else to `{appDocDir}/photos/<storageSubDir>` as a fallback.
  final String storageSubDir;

  /// Project the photo belongs to, used as the folder under plotdata/photos/.
  final String projectName;

  final Future<void> Function(String filePath, double? lat, double? lon) onAdd;
  final Future<void> Function(PhotoRecord photo) onDelete;

  const PhotoGalleryWidget({
    super.key,
    required this.photos,
    required this.storageSubDir,
    required this.projectName,
    required this.onAdd,
    required this.onDelete,
  });

  @override
  State<PhotoGalleryWidget> createState() => _PhotoGalleryWidgetState();
}

class _PhotoGalleryWidgetState extends State<PhotoGalleryWidget> {
  bool _capturing = false;

  Future<void> _capturePhoto() async {
    if (_capturing) return;
    setState(() => _capturing = true);
    try {
      final xFile = await ImagePicker().pickImage(
        source: ImageSource.camera,
        imageQuality: 85,
        maxWidth: 2048,
        requestFullMetadata: false,
      );
      if (xFile == null || !mounted) return;

      // Prefer shared storage (USB-visible, survives reinstall); fall back to
      // app-private storage when "All files access" isn't granted.
      final sharedDir = await FileService.instance
          .resolvePhotoDir(widget.projectName, widget.storageSubDir);
      final Directory photosDir;
      if (sharedDir != null) {
        photosDir = Directory(sharedDir);
      } else {
        final dir = await getApplicationDocumentsDirectory();
        photosDir = Directory(p.join(dir.path, 'photos', widget.storageSubDir));
        await photosDir.create(recursive: true);
      }

      final fileName = '${DateTime.now().millisecondsSinceEpoch}.jpg';
      final destPath = p.join(photosDir.path, fileName);
      await compute(_rotateAndSave, (xFile.path, destPath));

      final (lat, lon) = await _getGps();
      await widget.onAdd(destPath, lat, lon);
    } finally {
      if (mounted) setState(() => _capturing = false);
    }
  }

  Future<void> _confirmDelete(PhotoRecord photo) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove photo?'),
        content: const Text(
            'The photo will be removed from this record. The image file remains on device.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed == true) await widget.onDelete(photo);
  }

  void _viewPhotos(int initialIndex) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => PhotoViewerPage(
        photos: widget.photos,
        initialIndex: initialIndex,
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Photos', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 8),
        SizedBox(
          height: 88,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: widget.photos.length + 1,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              if (index == 0) {
                return GestureDetector(
                  onTap: _capturing ? null : _capturePhoto,
                  child: Container(
                    width: 80,
                    height: 80,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: colorScheme.outline),
                    ),
                    child: _capturing
                        ? const Center(
                            child: SizedBox(
                              width: 24,
                              height: 24,
                              child:
                                  CircularProgressIndicator(strokeWidth: 2),
                            ),
                          )
                        : Icon(Icons.add_a_photo_outlined,
                            color: colorScheme.primary),
                  ),
                );
              }
              final photo = widget.photos[index - 1];
              return GestureDetector(
                onTap: () => _viewPhotos(index - 1),
                onLongPress: () => _confirmDelete(photo),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    width: 80,
                    height: 80,
                    child: Image.file(
                      File(photo.filePath),
                      fit: BoxFit.cover,
                      isAntiAlias: true,
                      errorBuilder: (_, _, _) => ColoredBox(
                        color: Colors.grey.shade200,
                        child: const Icon(Icons.broken_image,
                            color: Colors.grey),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

