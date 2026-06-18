import 'dart:io';

import 'package:flutter/material.dart';

import '../models/photo_record.dart';

/// Full-screen, read-only swipeable photo viewer. Shared by the per-record
/// gallery (PhotoGalleryWidget) and the working-name photo summon. It never
/// adds or deletes — purely viewing — so it is safe to reuse anywhere.
///
/// When [photos] is empty it shows [emptyMessage] instead of a blank page, so
/// callers can push it unconditionally after fetching.
class PhotoViewerPage extends StatefulWidget {
  final List<PhotoRecord> photos;
  final int initialIndex;

  /// Optional name shown above the counter (e.g. the working name).
  final String? title;

  final String emptyMessage;

  const PhotoViewerPage({
    super.key,
    required this.photos,
    this.initialIndex = 0,
    this.title,
    this.emptyMessage = 'No photos',
  });

  @override
  State<PhotoViewerPage> createState() => _PhotoViewerPageState();
}

class _PhotoViewerPageState extends State<PhotoViewerPage> {
  late int _current;
  late PageController _pageController;

  @override
  void initState() {
    super.initState();
    _current = widget.initialIndex;
    _pageController = PageController(initialPage: widget.initialIndex);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isEmpty = widget.photos.isEmpty;
    final counter = isEmpty ? '' : '${_current + 1} / ${widget.photos.length}';

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: widget.title == null
            ? Text(counter)
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.title!,
                    style: const TextStyle(
                        fontSize: 16, fontStyle: FontStyle.italic),
                  ),
                  if (!isEmpty)
                    Text(counter, style: const TextStyle(fontSize: 12)),
                ],
              ),
      ),
      body: isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  widget.emptyMessage,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70, fontSize: 16),
                ),
              ),
            )
          : PageView.builder(
              controller: _pageController,
              onPageChanged: (i) => setState(() => _current = i),
              itemCount: widget.photos.length,
              itemBuilder: (context, index) => InteractiveViewer(
                child: Center(
                  child: Image.file(
                    File(widget.photos[index].filePath),
                    fit: BoxFit.contain,
                    isAntiAlias: true,
                    errorBuilder: (_, _, _) => const Icon(
                      Icons.broken_image,
                      size: 64,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}
