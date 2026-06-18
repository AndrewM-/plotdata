import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:go_router/go_router.dart';
import '../screen_accents.dart';

/// Renders a bundled Markdown document (the User Manual, Quick Start Guide, …)
/// from app assets. Works fully offline — everything is baked into the APK, so
/// it is available in the field with no connectivity.
///
/// Supports an in-page table of contents:
///   * The app bar **Contents** button lists every heading and jumps to it.
///   * Author-written anchor links (`[Photos](#add-photos)`) scroll to the
///     matching heading, using the GitHub slug convention.
///   * Links to another doc route (`[Manual](/manual)`) navigate there.
///
/// Images are resolved against `assets/docs/`, so a document can reference a
/// screenshot simply as `![alt](images/foo.png)`.
class MarkdownDocScreen extends StatefulWidget {
  const MarkdownDocScreen({
    super.key,
    required this.title,
    required this.assetPath,
  });

  /// AppBar title, e.g. 'User Manual'.
  final String title;

  /// Bundled asset path, e.g. 'assets/docs/user_manual.md'.
  final String assetPath;

  @override
  State<MarkdownDocScreen> createState() => _MarkdownDocScreenState();
}

class _MarkdownDocScreenState extends State<MarkdownDocScreen> {
  final ScrollController _scrollController = ScrollController();
  List<_DocSection>? _sections;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final raw = await rootBundle.loadString(widget.assetPath);
      if (mounted) setState(() => _sections = _parse(raw));
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  /// Splits the document at heading lines so each heading can carry a key to
  /// scroll to. `#` lines inside fenced code blocks are ignored.
  static List<_DocSection> _parse(String markdown) {
    final sections = <_DocSection>[];
    final buffer = <String>[];
    final headingRe = RegExp(r'^(#{1,6})\s+(.*)$');
    final fenceRe = RegExp(r'^\s*(```|~~~)');
    final usedSlugs = <String, int>{};
    bool inFence = false;
    int? level;
    String? title;
    String? slug;

    void flush() {
      if (buffer.isEmpty) return;
      sections.add(_DocSection(
        text: buffer.join('\n'),
        level: level,
        title: title,
        slug: slug,
      ));
      buffer.clear();
    }

    for (final line in markdown.split('\n')) {
      if (fenceRe.hasMatch(line)) {
        inFence = !inFence;
        buffer.add(line);
        continue;
      }
      final match = inFence ? null : headingRe.firstMatch(line);
      if (match != null) {
        flush();
        level = match.group(1)!.length;
        title = match.group(2)!.trim();
        slug = _slugify(title, usedSlugs);
      }
      buffer.add(line);
    }
    flush();
    return sections;
  }

  /// GitHub-style heading anchor: lowercase, drop punctuation (keep word chars,
  /// spaces and hyphens), spaces → hyphens, de-duplicate with a numeric suffix.
  static String _slugify(String text, Map<String, int> used) {
    var base = text.toLowerCase().trim();
    base = base.replaceAll(RegExp(r'[^\w\- ]'), '');
    base = base.replaceAll(' ', '-');
    final count = used[base] ?? 0;
    used[base] = count + 1;
    return count == 0 ? base : '$base-$count';
  }

  void _scrollToSlug(String slug) {
    final sections = _sections;
    if (sections == null) return;
    GlobalKey? key;
    for (final s in sections) {
      if (s.slug == slug) {
        key = s.key;
        break;
      }
    }
    final ctx = key?.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
      );
    }
  }

  void _onTapLink(String text, String? href, String title) {
    if (href == null) return;
    if (href.startsWith('#')) {
      _scrollToSlug(href.substring(1));
    } else if (href.startsWith('/')) {
      // Cross-document link, e.g. /manual or /quick-start.
      context.push(href);
    }
    // Other schemes (http, …) are intentionally ignored: this is an offline
    // field manual, so external links would dead-end with no connectivity.
  }

  void _showContents() {
    final headings =
        _sections?.where((s) => s.slug != null).toList() ?? const [];
    if (headings.isEmpty) return;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetCtx) => ListView(
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Text('Contents',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          ),
          for (final h in headings)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.only(
                left: 16.0 + ((h.level ?? 1) - 1) * 16.0,
                right: 16,
              ),
              title: Text(h.title ?? ''),
              onTap: () {
                Navigator.pop(sheetCtx);
                _scrollToSlug(h.slug!);
              },
            ),
        ],
      ),
    );
  }

  /// Vertical breathing room before a section, keyed off its heading level so
  /// top-level topics (`#` / `##`) get a clear gap and sub-topics (`###`) a
  /// smaller one. The first (preamble) section gets none.
  double _topGap(int? level, bool isFirst) {
    if (isFirst) return 0;
    return switch (level) {
      1 || 2 => 28,
      3 => 16,
      _ => 8,
    };
  }

  Widget _buildImage(Uri uri, String? imageTitle, String? alt) {
    final path = uri.toString();
    final assetUri = path.startsWith('assets/') ? path : 'assets/docs/$path';
    return Image.asset(
      assetUri,
      fit: BoxFit.fitWidth,
      errorBuilder: (context, _, _) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text(
          '[missing image: ${alt ?? path}]',
          style: TextStyle(
            color: Theme.of(context).colorScheme.error,
            fontStyle: FontStyle.italic,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sections = _sections;
    final hasHeadings = sections?.any((s) => s.slug != null) ?? false;
    return Scaffold(
      backgroundColor: kScaffoldCream,
      appBar: AppBar(
        backgroundColor: kProjectsAccent,
        foregroundColor: Colors.white,
        title: Text(widget.title),
        actions: [
          if (hasHeadings)
            IconButton(
              icon: const Icon(Icons.list),
              tooltip: 'Contents',
              onPressed: _showContents,
            ),
        ],
      ),
      body: _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text('Could not load ${widget.title}.\n\n$_error',
                    textAlign: TextAlign.center),
              ),
            )
          : sections == null
              ? const Center(child: CircularProgressIndicator())
              : SingleChildScrollView(
                  controller: _scrollController,
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (i, section) in sections.indexed)
                        Padding(
                          padding:
                              EdgeInsets.only(top: _topGap(section.level, i == 0)),
                          child: MarkdownBody(
                            key: section.key,
                            data: section.text,
                            selectable: true,
                            onTapLink: _onTapLink,
                            imageBuilder: _buildImage,
                          ),
                        ),
                    ],
                  ),
                ),
    );
  }
}

/// One slice of a document — the text from a heading up to (but not including)
/// the next heading. The first slice may be preamble with no heading.
class _DocSection {
  _DocSection({
    required this.text,
    this.level,
    this.title,
    this.slug,
  }) : key = GlobalKey();

  final String text;
  final int? level;
  final String? title;
  final String? slug;
  final GlobalKey key;
}
