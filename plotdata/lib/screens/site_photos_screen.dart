import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../models/photo_record.dart';
import '../screen_accents.dart';
import '../repositories/photo_repository.dart';
import '../repositories/plot_repository.dart';
import '../repositories/project_repository.dart';
import '../widgets/photo_gallery_widget.dart';

class SitePhotosScreen extends StatefulWidget {
  final int projectId;
  final int siteId;

  const SitePhotosScreen({
    super.key,
    required this.projectId,
    required this.siteId,
  });

  @override
  State<SitePhotosScreen> createState() => _SitePhotosScreenState();
}

class _SitePhotosScreenState extends State<SitePhotosScreen> {
  List<PhotoRecord> _photos = [];
  String _siteNumber = '';
  String _projectName = '';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final plot = await PlotRepository.instance.getPlotById(widget.siteId);
    final project =
        await ProjectRepository.instance.getProjectById(widget.projectId);
    final photos =
        await PhotoRepository.instance.getPhotosForPlot(widget.siteId);
    if (!mounted) return;
    setState(() {
      _siteNumber = plot?.siteNumber ?? '';
      _projectName = project?.projectName ?? '';
      _photos = photos;
      _loading = false;
    });
  }

  Future<void> _addPhoto(String filePath, double? lat, double? lon) async {
    await PhotoRepository.instance
        .insertPlotPhoto(widget.siteId, filePath, lat, lon);
    final photos =
        await PhotoRepository.instance.getPhotosForPlot(widget.siteId);
    if (mounted) setState(() => _photos = photos);
  }

  Future<void> _deletePhoto(PhotoRecord photo) async {
    await PhotoRepository.instance.deletePlotPhoto(photo.id!);
    final photos =
        await PhotoRepository.instance.getPhotosForPlot(widget.siteId);
    if (mounted) setState(() => _photos = photos);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kScaffoldCream,
      appBar: AppBar(
        backgroundColor: kSitesAccent,
        foregroundColor: Colors.white,
        title: Text(
            _siteNumber.isNotEmpty ? 'Photos — $_siteNumber' : 'Site Photos'),
        leading: BackButton(onPressed: () => context.pop()),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Padding(
              padding: const EdgeInsets.all(16),
              child: PhotoGalleryWidget(
                photos: _photos,
                storageSubDir: 'sites',
                projectName: _projectName,
                onAdd: _addPhoto,
                onDelete: _deletePhoto,
              ),
            ),
    );
  }
}
