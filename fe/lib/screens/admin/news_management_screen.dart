import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../models/news_post.dart';
import '../../models/pagination.dart';
import '../../services/api_client.dart';
import '../../services/locale_provider.dart';
import '../../services/news_service.dart';
import '../../theme/app_theme.dart';
import '../../utils/file_extension.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/authed_image.dart';
import '../../widgets/async_state_views.dart';
import '../../widgets/pagination_bar.dart';

/// Research news: write a post, attach a photo, switch it on.
///
/// The switch is the whole point — a post is invisible to the public until an
/// administrator publishes it, so drafts can be prepared ahead of an
/// announcement.
class NewsManagementScreen extends StatefulWidget {
  const NewsManagementScreen({super.key});

  @override
  State<NewsManagementScreen> createState() => _NewsManagementScreenState();
}

class _NewsManagementScreenState extends State<NewsManagementScreen> {
  final NewsService _service = NewsService();
  final TextEditingController _searchController = TextEditingController();
  Timer? _searchDebounce;

  List<NewsPost> _items = const [];
  Pagination _pagination = const Pagination.empty();

  bool _isLoading = true;
  String? _error;
  int _page = 1;
  String? _statusFilter;
  int _loadSeq = 0;

  int _publishedCount = 0;
  int _draftCount = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final seq = ++_loadSeq;
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final result = await _service.adminList(
        page: _page,
        status: _statusFilter,
        search: _searchController.text.trim(),
      );

      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _items = result.page.items;
        _pagination = result.page.pagination;
        _publishedCount = result.publishedCount;
        _draftCount = result.draftCount;
        _isLoading = false;
      });
    } on ApiException catch (e) {
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _error = e.message;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _error = LocaleProvider.tr(
          context,
          id: 'Gagal memuat berita. Silakan coba lagi.',
          en: 'Failed to load news. Please try again.',
          listen: false,
        );
        _isLoading = false;
      });
    }
  }

  void _report(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? AppTheme.error : AppTheme.success,
      ),
    );
  }

  Future<void> _toggle(NewsPost post) async {
    try {
      final updated = await _service.toggle(post.id);
      if (!mounted) return;
      _report(
        updated.isPublished
            ? LocaleProvider.tr(
                context,
                id: 'Berita diterbitkan.',
                en: 'Published.',
                listen: false,
              )
            : LocaleProvider.tr(
                context,
                id: 'Disembunyikan dari beranda.',
                en: 'Hidden from the site.',
                listen: false,
              ),
      );
      await _load();
    } on ApiException catch (e) {
      _report(e.message, isError: true);
    }
  }

  Future<void> _showDetails(NewsPost post) async {
    String t(String k) => LocaleProvider.of(context, k, listen: false);
    final fmt = DateFormat('dd MMM yyyy HH:mm');
    await showAppAlertDialog<void>(
      context: context,
      title: post.title,
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${t('col.status')}: ${post.isPublished ? t('common.published') : t('common.draft')} · '
              '${t('col.sortOrder')}: ${post.sortOrder}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (post.publishedAt != null)
              Text(
                '${t('col.publishedAt')}: ${fmt.format(post.publishedAt!.toLocal())}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            const SizedBox(height: 10),
            Text(post.summary, style: const TextStyle(fontWeight: FontWeight.w600)),
            if (post.body != null && post.body!.trim().isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(post.body!),
            ],
          ],
        ),
      ),
      actions: [
        ElevatedButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('common.close')),
        ),
      ],
    );
  }

  Future<void> _edit([NewsPost? post]) async {
    final saved = await showAppDialog<bool>(
      context: context,
      maxWidth: 520,
      builder: (_) => _PostEditor(post: post),
    );

    if (saved == true) await _load();
  }

  Future<void> _delete(NewsPost post) async {
    String tr(String id, String en) =>
        LocaleProvider.tr(context, id: id, en: en, listen: false);
    final confirmed = await showAppAlertDialog<bool>(
      context: context,
      title: tr('Hapus berita', 'Delete post'),
      content: Text(
        tr(
          'Hapus "${post.title}"? Tindakan ini tidak dapat dibatalkan.',
          'Delete "${post.title}"? This cannot be undone.',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(tr('BATAL', 'CANCEL')),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(backgroundColor: AppTheme.error),
          onPressed: () => Navigator.pop(context, true),
          child: Text(tr('HAPUS', 'DELETE')),
        ),
      ],
    );

    if (confirmed != true) return;

    try {
      await _service.delete(post.id);
      if (!mounted) return;
      _report(tr('Berita dihapus.', 'Post deleted.'));
      await _load();
    } on ApiException catch (e) {
      _report(e.message, isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isNarrow = MediaQuery.of(context).size.width < 600;
    String tr(String id, String en) =>
        LocaleProvider.tr(context, id: id, en: en);

    return Padding(
      padding: EdgeInsets.all(isNarrow ? 16 : 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      LocaleProvider.of(context, 'nav.news'),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    Text(
                      tr(
                        '$_publishedCount terbit, $_draftCount draf',
                        '$_publishedCount published, $_draftCount draft${_draftCount == 1 ? '' : 's'}',
                      ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: LocaleProvider.of(context, 'common.refresh'),
                onPressed: _load,
                icon: const Icon(Icons.refresh, size: 20),
              ),
              ElevatedButton.icon(
                onPressed: () => _edit(),
                style: ElevatedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  minimumSize: const Size(0, 38),
                ),
                icon: const Icon(Icons.add, size: 16),
                label: Text(
                  tr('BARU', 'NEW'),
                  style: const TextStyle(fontSize: 12.5),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          TextField(
            controller: _searchController,
            onChanged: (_) {
              _searchDebounce?.cancel();
              _searchDebounce = Timer(const Duration(milliseconds: 350), () {
                _page = 1;
                _load();
              });
            },
            decoration: InputDecoration(
              hintText: LocaleProvider.of(context, 'common.searchPlaceholder'),
              prefixIcon: const Icon(Icons.search_rounded, size: 18),
              isDense: true,
              suffixIcon: _searchController.text.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.close, size: 16),
                      onPressed: () {
                        _searchController.clear();
                        _page = 1;
                        _load();
                      },
                    ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final option in [
                (null, LocaleProvider.of(context, 'common.all')),
                ('published', LocaleProvider.of(context, 'common.published')),
                ('draft', LocaleProvider.of(context, 'common.draft')),
              ])
                _FilterChip(
                  label: option.$2,
                  selected: _statusFilter == option.$1,
                  onTap: () {
                    setState(() {
                      _statusFilter = option.$1;
                      _page = 1;
                    });
                    _load();
                  },
                ),
            ],
          ),
          const SizedBox(height: 16),

          Expanded(child: _buildBody()),
        ],
      ),
    );
  }

  Widget _buildBody() {
    String tr(String id, String en) =>
        LocaleProvider.tr(context, id: id, en: en);
    if (_isLoading) {
      return LoadingView(
        message: tr('Memuat berita riset…', 'Loading posts...'),
      );
    }
    if (_error != null) return ErrorView(message: _error!, onRetry: _load);

    if (_items.isEmpty) {
      return EmptyView(
        message: tr(
          'Belum ada berita — ketuk BARU untuk menulis',
          'No posts yet — tap NEW to write one',
        ),
        icon: Icons.article_outlined,
      );
    }

    return Column(
      children: [
        Expanded(
          child: RefreshIndicator(
            onRefresh: _load,
            child: ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              itemCount: _items.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, index) => _PostCard(
                post: _items[index],
                onDetails: () => _showDetails(_items[index]),
                onToggle: () => _toggle(_items[index]),
                onEdit: () => _edit(_items[index]),
                onDelete: () => _delete(_items[index]),
              ),
            ),
          ),
        ),
        PaginationBar(
          pagination: _pagination,
          onPageChanged: (p) {
            setState(() => _page = p);
            _load();
          },
        ),
      ],
    );
  }
}

class _FilterChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: AppRadius.pillBorder,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? AppTheme.primary : AppTheme.surface,
          borderRadius: AppRadius.pillBorder,
          border: Border.all(
            color: selected ? AppTheme.primary : AppTheme.border,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w600,
            color: selected ? Colors.white : AppTheme.textMuted,
          ),
        ),
      ),
    );
  }
}

class _PostCard extends StatelessWidget {
  final NewsPost post;
  final VoidCallback onDetails;
  final VoidCallback onToggle;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const _PostCard({
    required this.post,
    required this.onDetails,
    required this.onToggle,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceCard,
        borderRadius: AppRadius.cardBorder,
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 84,
                height: 64,
                decoration: BoxDecoration(
                  color: AppColors.canvasLight,
                  borderRadius: BorderRadius.circular(10),
                ),
                foregroundDecoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.borderSubtle),
                ),
                clipBehavior: Clip.antiAlias,
                child: SizedBox.expand(
                  child: AuthedImage(
                    path: post.imagePath,
                    fit: BoxFit.cover,
                    placeholder: const _Thumb(),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            post.title,
                            style: Theme.of(context).textTheme.titleMedium,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: post.isPublished
                                ? AppTheme.successLight
                                : AppTheme.background,
                            borderRadius: AppRadius.pillBorder,
                          ),
                          child: Text(
                            post.isPublished
                                ? LocaleProvider.of(context, 'common.published')
                                    .toUpperCase()
                                : LocaleProvider.of(context, 'common.draft')
                                    .toUpperCase(),
                            style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w600,
                              color: post.isPublished
                                  ? AppTheme.success
                                  : AppTheme.textMuted,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      post.summary,
                      style: Theme.of(context).textTheme.bodySmall,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 8,
                      runSpacing: 2,
                      children: [
                        Text(
                          '#${post.sortOrder}',
                          style: const TextStyle(fontSize: 11, color: AppColors.textMuted),
                        ),
                        if (post.publishedAt != null)
                          Text(
                            DateFormat('dd MMM yyyy').format(post.publishedAt!.toLocal()),
                            style: const TextStyle(fontSize: 11, color: AppColors.textMuted),
                          ),
                        if (post.hasImage)
                          Text(
                            LocaleProvider.of(context, 'common.photo'),
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppColors.tealAccent,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        if (post.hasVideo)
                          const Text(
                            'Video',
                            style: TextStyle(
                              fontSize: 11,
                              color: AppColors.infoAccent,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Divider(height: 1),
          ),
          Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              TextButton.icon(
                onPressed: onDetails,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: const Icon(Icons.info_outline_rounded, size: 15),
                label: Text(
                  LocaleProvider.of(context, 'common.details'),
                  style: const TextStyle(fontSize: 12),
                ),
              ),
              TextButton.icon(
                onPressed: onToggle,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: Icon(
                  post.isPublished
                      ? Icons.toggle_on
                      : Icons.toggle_off_outlined,
                  size: 17,
                ),
                label: Text(
                  post.isPublished
                      ? LocaleProvider.of(context, 'common.hide')
                      : LocaleProvider.of(context, 'common.publish'),
                  style: const TextStyle(fontSize: 12),
                ),
              ),
              TextButton.icon(
                onPressed: onEdit,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: const Icon(Icons.edit_outlined, size: 15),
                label: Text(
                  LocaleProvider.of(context, 'common.edit'),
                  style: const TextStyle(fontSize: 12),
                ),
              ),
              TextButton.icon(
                onPressed: onDelete,
                icon: const Icon(Icons.delete_outline, size: 15),
                label: Text(
                  LocaleProvider.of(context, 'common.delete'),
                  style: const TextStyle(fontSize: 12),
                ),
                style: TextButton.styleFrom(
                  foregroundColor: AppTheme.error,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb();

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppTheme.background,
      alignment: Alignment.center,
      child: const Icon(
        Icons.image_outlined,
        size: 20,
        color: AppTheme.borderDark,
      ),
    );
  }
}

/// Write or edit a post. Publishing is a separate action on the card, so
/// saving never puts something on the public site by surprise.
class _PostEditor extends StatefulWidget {
  final NewsPost? post;

  const _PostEditor({this.post});

  @override
  State<_PostEditor> createState() => _PostEditorState();
}

class _PostEditorState extends State<_PostEditor> {
  final NewsService _service = NewsService();
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();

  late final TextEditingController _title;
  late final TextEditingController _summary;
  late final TextEditingController _body;
  late final TextEditingController _sortOrder;
  bool _isPublished = false;

  Uint8List? _imageBytes;
  String? _imageName;

  Uint8List? _videoBytes;
  String? _videoName;

  double? _videoProgress;
  bool _removeImage = false;
  bool _removeVideo = false;

  bool _saving = false;
  String? _error;
  int? _createdPostId;

  bool get _isNew => widget.post == null && _createdPostId == null;

  @override
  void initState() {
    super.initState();
    final post = widget.post;
    _title = TextEditingController(text: post?.title ?? '');
    _summary = TextEditingController(text: post?.summary ?? '');
    _body = TextEditingController(text: post?.body ?? '');
    _sortOrder = TextEditingController(text: '${post?.sortOrder ?? 0}');
    _isPublished = post?.isPublished ?? false;
  }

  @override
  void dispose() {
    _title.dispose();
    _summary.dispose();
    _body.dispose();
    _sortOrder.dispose();
    super.dispose();
  }

  Future<void> _pickImage() async {
    // `FileType.image` rather than an extension list: an extension-based
    // `accept` attribute is not something a mobile browser can reliably turn
    // into an Android file-chooser filter, whereas `image/*` is understood by
    // both. Broader than the four types the backend takes, so the name is
    // checked below.
    final result = await FilePicker.pickFiles(
      type: FileType.image,
      // Web has no path to read from, and the upload sends bytes either way.
      withData: true,
    );

    final file = result?.files.firstOrNull;
    if (file?.bytes == null) return;

    if (!mounted) return;

    if (!hasExtension(file!.name, const ['jpg', 'jpeg', 'png', 'webp'])) {
      setState(
        () => _error = LocaleProvider.tr(
          context,
          id: 'Pilih gambar JPEG, PNG, atau WebP.',
          en: 'Choose a JPEG, PNG or WebP image.',
          listen: false,
        ),
      );
      return;
    }

    if (file.bytes!.length > 4 * 1024 * 1024) {
      setState(
        () => _error = LocaleProvider.tr(
          context,
          id: 'Ukuran gambar melebihi 4 MB.',
          en: 'That image is larger than 4 MB.',
          listen: false,
        ),
      );
      return;
    }

    setState(() {
      _imageBytes = file.bytes;
      _imageName = file.name;
      _removeImage = false;
      _error = null;
    });
  }

  Future<void> _pickVideo() async {
    // FileType.any, never FileType.custom: an extension list means three
    // different things across desktop, Android and mobile web, and on mobile
    // web a file reported as application/octet-stream simply greys out and
    // cannot be selected. The name is checked below instead.
    final result = await FilePicker.pickFiles(
      type: FileType.any,
      withData: true,
    );

    final file = result?.files.firstOrNull;
    if (file?.bytes == null) return;

    if (!mounted) return;

    if (!hasExtension(file!.name, const ['mp4', 'webm'])) {
      setState(
        () => _error = LocaleProvider.tr(
          context,
          id: 'Pilih video MP4 atau WebM.',
          en: 'Choose an MP4 or WebM video.',
          listen: false,
        ),
      );
      return;
    }

    if (file.bytes!.length > 50 * 1024 * 1024) {
      setState(
        () => _error = LocaleProvider.tr(
          context,
          id: 'Ukuran video melebihi 50 MB.',
          en: 'That video is larger than 50 MB.',
          listen: false,
        ),
      );
      return;
    }

    setState(() {
      _videoBytes = file.bytes;
      _videoName = file.name;
      _removeVideo = false;
      _error = null;
    });
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      final saved = await _service.save(
        id: widget.post?.id ?? _createdPostId,
        title: _title.text.trim(),
        summary: _summary.text.trim(),
        body: _body.text.trim(),
        sortOrder: int.tryParse(_sortOrder.text.trim()) ?? 0,
        isPublished: _isPublished,
        imageBytes: _imageBytes,
        imageName: _imageName,
        removeImage: _removeImage,
        removeVideo: _removeVideo,
      );
      _createdPostId ??= saved.id;

      // After the post, not with it: a new post has no id until it is saved,
      // and the video is attached to an id.
      if (_videoBytes != null) {
        await _service.uploadVideo(
          postId: saved.id,
          bytes: _videoBytes!,
          filename: _videoName ?? 'video.mp4',
          onProgress: (p) {
            if (mounted) setState(() => _videoProgress = p);
          },
        );
      }

      if (!mounted) return;
      Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _videoProgress = null;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _videoProgress = null;
        _error = readableError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    String t(String k) => LocaleProvider.of(context, k);
    String tr(String id, String en) =>
        LocaleProvider.tr(context, id: id, en: en);

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _isNew ? tr('Berita baru', 'New post') : tr('Ubah berita', 'Edit post'),
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 16),
          Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  controller: _title,
                  decoration: InputDecoration(labelText: t('col.title')),
                  validator: (v) => (v == null || v.trim().isEmpty)
                      ? LocaleProvider.tr(
                          context,
                          id: 'Judul wajib diisi',
                          en: 'Title is required',
                          listen: false,
                        )
                      : null,
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _summary,
                  minLines: 2,
                  maxLines: 3,
                  decoration: InputDecoration(
                    labelText: t('col.summary'),
                    hintText: tr(
                      'Ringkasan yang ditampilkan di kartu berita',
                      'The line shown on the slide',
                    ),
                  ),
                  validator: (v) => (v == null || v.trim().isEmpty)
                      ? LocaleProvider.tr(
                          context,
                          id: 'Ringkasan wajib diisi',
                          en: 'Summary is required',
                          listen: false,
                        )
                      : null,
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _body,
                  minLines: 3,
                  maxLines: 8,
                  decoration: InputDecoration(
                    labelText: tr(
                      'Artikel lengkap (opsional)',
                      'Full article (optional)',
                    ),
                    hintText: tr(
                      'Ditampilkan saat tombol Baca Selengkapnya ditekan',
                      'Shown behind "Read more"',
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    SizedBox(
                      width: 110,
                      child: TextFormField(
                        controller: _sortOrder,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: LocaleProvider.of(context, 'col.sortOrder'),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          LocaleProvider.of(context, 'common.published'),
                          style: const TextStyle(fontSize: 13),
                        ),
                        value: _isPublished,
                        onChanged: (v) => setState(() => _isPublished = v),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                _buildImagePicker(context),
                const SizedBox(height: 20),
                _buildVideoPicker(context),

                if (_error != null) ...[
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppTheme.errorLight,
                      border: Border.all(color: AppTheme.error),
                    ),
                    child: Text(
                      _error!,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: _saving ? null : () => Navigator.pop(context, _createdPostId != null),
                child: Text(t('common.cancel').toUpperCase()),
              ),
              const SizedBox(width: 8),
              ElevatedButton(
                onPressed: _saving ? null : _save,
                child: _saving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Text(t('common.save').toUpperCase()),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Width of the choose/replace button in both pickers.
  ///
  /// Fixed, and shared, so the two rows line up: the control on the left, what
  /// was chosen on the right, at the same x in both. They used to disagree —
  /// the photo put its thumbnail first and its button second, the video the
  /// other way round — and two rows of the same form reading in opposite
  /// directions is the kind of thing that is only invisible to whoever wrote
  /// it.
  static const double _pickerButtonWidth = 150;

  /// The shared shape of both pickers: control, gap, result.
  Widget _pickerRow({required Widget button, required Widget result}) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: _pickerButtonWidth, child: button),
        const SizedBox(width: 12),
        Expanded(child: result),
      ],
    );
  }

  Widget _buildImagePicker(BuildContext context) {
    String tr(String id, String en) =>
        LocaleProvider.tr(context, id: id, en: en);
    final existing = widget.post?.imagePath;
    final hasNew = _imageBytes != null;
    final showsExisting = existing != null && !hasNew && !_removeImage;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          LocaleProvider.of(context, 'common.photo'),
          style: Theme.of(context).textTheme.labelLarge,
        ),
        const SizedBox(height: 8),
        _pickerRow(
          button: OutlinedButton.icon(
            onPressed: _saving ? null : _pickImage,
            icon: const Icon(Icons.upload_outlined, size: 16),
            label: Text(
              hasNew ? tr('GANTI', 'CHANGE') : tr('PILIH', 'CHOOSE'),
            ),
          ),
          result: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 96,
                height: 72,
                decoration: BoxDecoration(
                  color: AppColors.canvasLight,
                  borderRadius: BorderRadius.circular(10),
                ),
                foregroundDecoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.borderSubtle),
                ),
                clipBehavior: Clip.antiAlias,
                child: SizedBox.expand(
                  child: hasNew
                      ? Image.memory(_imageBytes!, fit: BoxFit.cover)
                      : AuthedImage(
                          path: showsExisting ? widget.post?.imagePath : null,
                          fit: BoxFit.cover,
                          placeholder: const _Thumb(),
                        ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      hasNew
                          ? (_imageName ?? '')
                          : (_removeImage
                                ? tr(
                                    'Foto akan dihapus saat disimpan',
                                    'Photo will be removed on save',
                                  )
                                : (showsExisting
                                      ? tr(
                                          'Foto sudah terpasang.',
                                          'A photo is already attached.',
                                        )
                                      : tr(
                                          'Belum ada foto.',
                                          'No photo attached.',
                                        ))),
                      style: Theme.of(context).textTheme.labelSmall,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (showsExisting)
                      TextButton(
                        onPressed: _saving
                            ? null
                            : () => setState(() => _removeImage = true),
                        style: TextButton.styleFrom(
                          foregroundColor: AppTheme.error,
                          padding: EdgeInsets.zero,
                          minimumSize: const Size(0, 32),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text(tr('HAPUS FOTO', 'REMOVE PHOTO')),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Text(
          tr(
            'JPEG, PNG, atau WebP, maksimal 4 MB.',
            'JPEG, PNG or WebP, up to 4 MB.',
          ),
          style: Theme.of(context).textTheme.labelSmall,
        ),
      ],
    );
  }

  Widget _buildVideoPicker(BuildContext context) {
    String tr(String id, String en) =>
        LocaleProvider.tr(context, id: id, en: en);
    final chosen = _videoBytes != null;
    final existing = (widget.post?.hasVideo ?? false) && !_removeVideo;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Video', style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: 8),
        _pickerRow(
          button: OutlinedButton.icon(
            onPressed: _saving ? null : _pickVideo,
            icon: const Icon(Icons.movie_outlined, size: 16),
            label: Text(
              chosen || existing
                  ? tr('GANTI', 'REPLACE')
                  : tr('PILIH', 'CHOOSE'),
            ),
          ),
          result: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  chosen
                      ? _videoName!
                      : (_removeVideo
                            ? tr(
                                'Video akan dihapus saat disimpan',
                                'Video will be removed on save',
                              )
                            : (existing
                                  ? tr('Video terpasang', 'Video attached')
                                  : tr('Belum ada video', 'No video attached'))),
                  style: Theme.of(context).textTheme.labelSmall,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (existing && !chosen)
                TextButton(
                  onPressed: _saving
                      ? null
                      : () => setState(() => _removeVideo = true),
                  style: TextButton.styleFrom(
                    foregroundColor: AppTheme.error,
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(0, 30),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(tr('HAPUS VIDEO', 'REMOVE VIDEO')),
                ),
            ],
          ),
        ),
        if (_videoProgress != null) ...[
          const SizedBox(height: 8),
          LinearProgressIndicator(value: _videoProgress),
          const SizedBox(height: 4),
          Text(
            tr(
              'Mengunggah video ${(_videoProgress! * 100).toStringAsFixed(0)}%',
              'Uploading video ${(_videoProgress! * 100).toStringAsFixed(0)}%',
            ),
            style: Theme.of(context).textTheme.labelSmall,
          ),
        ],
      ],
    );
  }
}
