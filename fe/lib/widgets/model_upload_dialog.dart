import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../services/api_client.dart';
import '../services/locale_provider.dart';
import '../services/model_upload_service.dart';
import '../utils/archive_source.dart';
import '../utils/file_archive.dart';

class ModelUploadDialog extends StatefulWidget {
  const ModelUploadDialog({
    super.key,
    this.service,
    this.embedded = false,
    this.onChanged,
  });
  final ModelUploadService? service;
  final bool embedded;
  final VoidCallback? onChanged;
  @override
  State<ModelUploadDialog> createState() => _ModelUploadDialogState();
}

String _toModelSlug(String text) {
  final s = text
      .toLowerCase()
      .trim()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  return s.length > 80 ? s.substring(0, 80) : s;
}

class _ModelUploadDialogState extends State<ModelUploadDialog>
    with WidgetsBindingObserver {
  static const _terminalStates = {'active', 'failed', 'cancelled', 'expired'};

  late final _service = widget.service ?? ModelUploadService();
  final _form = GlobalKey<FormState>();
  final _id = TextEditingController();
  final _version = TextEditingController(text: '1.0.0');
  final _name = TextEditingController();
  final _description = TextEditingController();
  bool _slugTouched = false;
  List<Map<String, dynamic>> _sessions = [];
  Map<String, dynamic>? _session;
  ArchiveSource? _source;
  Timer? _poll;
  CancelToken? _cancel;
  bool _busy = false;
  bool _pollInFlight = false;
  bool _paused = false;
  int _progress = 0;
  String _phase = '';
  String? _error;
  int _selectionRevision = 0;
  int? _selectedId;
  bool _selecting = false;
  int _listRevision = 0;
  int _page = 1;
  int _lastPage = 1;
  bool _listing = false;
  final _query = TextEditingController();
  String _search = '';
  String? _creationManifest;
  String? _creationKey;

  bool get _shouldPollSession {
    final s = _session;
    if (s == null || _paused || _busy) return false;
    final state = s['state']?.toString() ?? '';
    final hasOp = s['operation'] != null;
    return hasOp || !_terminalStates.contains(state);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _reload();
    _poll = Timer.periodic(const Duration(seconds: 3), (_) => _pollOnce());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _paused = true;
    } else if (state == AppLifecycleState.resumed) {
      if (_paused) {
        _paused = false;
        _pollOnce();
      }
    }
  }

  Future<void> _pollOnce() async {
    if (_pollInFlight || !_shouldPollSession) return;
    final revision = _selectionRevision;
    final selected = _session;
    if (selected == null) return;
    _pollInFlight = true;
    try {
      final fresh = await _service.control(
        '/admin/model-uploads/${selected['id']}',
        'GET',
        null,
      );
      if (mounted &&
          revision == _selectionRevision &&
          _selectedId == selected['id']) {
        setState(() {
          _session = fresh;
          _error = null;
          _sessions = [
            for (final item in _sessions)
              item['id'] == fresh['id'] ? fresh : item,
          ];
        });
      }
    } catch (error) {
      if (mounted && revision == _selectionRevision) {
        setState(() => _error = readableError(error));
      }
    } finally {
      _pollInFlight = false;
    }
  }

  Future<void> _reload({int? page}) async {
    final revision = ++_listRevision;
    final target = page ?? _page;
    setState(() => _listing = true);
    try {
      final sessions = await _service.list(page: target, search: _search);
      if (mounted && revision == _listRevision) {
        setState(() {
          _sessions = sessions;
          _page = target;
          _lastPage = _service.lastPage;
        });
      }
    } catch (error) {
      if (mounted && revision == _listRevision) {
        setState(() => _error = readableError(error));
      }
    } finally {
      if (mounted && revision == _listRevision) {
        setState(() => _listing = false);
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    _cancel?.cancel();
    _source?.close();
    for (final controller in [_id, _version, _name, _description, _query]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _pick() async {
    // Web picker supplies whole bytes: prohibit that path before opening it.
    if (kIsWeb) return;
    // Use FileType.any because Android SAF often disables custom .h5/.keras files.
    final result = await FilePicker.pickFiles(
      type: FileType.any,
      withData: false,
    );
    if (result == null || result.files.single.path == null) return;
    final pickedName = result.files.single.name;
    if (!RegExp(r'\.(h5|keras)$', caseSensitive: false).hasMatch(pickedName)) {
      if (mounted) {
        setState(() {
          _error = LocaleProvider.tr(
            context,
            id: 'Pilih file bobot berformat .h5 atau .keras.',
            en: 'Select a weight file ending in .h5 or .keras.',
            listen: false,
          );
        });
      }
      return;
    }
    final source = await openFileArchive(
      result.files.single.path!,
      filename: pickedName,
    );
    await _source?.close();
    if (!mounted) {
      await source.close();
      return;
    }
    setState(() {
      _source = source;
      _error = null;
      if (_session == null && _name.text.trim().isEmpty) {
        final base = source.filename
            .replaceAll(RegExp(r'\.(h5|keras)$', caseSensitive: false), '')
            .replaceAll(RegExp(r'[_-]+'), ' ')
            .trim();
        if (base.isNotEmpty) {
          _name.text = base;
          if (!_slugTouched) _id.text = _toModelSlug(base);
        }
      }
    });
  }

  Future<void> _select(int? id) async {
    final revision = ++_selectionRevision;
    final source = _source;
    setState(() {
      _source = null;
      _session = null;
      _selectedId = id;
      _selecting = id != null;
      _phase = '';
      _error = null;
      if (id == null) {
        _id.clear();
        _version.text = '1.0.0';
        _name.clear();
        _description.clear();
        _slugTouched = false;
      }
    });
    await source?.close();
    if (id == null || !mounted || revision != _selectionRevision) return;
    try {
      final session = await _service.control(
        '/admin/model-uploads/$id',
        'GET',
        null,
      );
      if (!mounted || revision != _selectionRevision) return;
      final manifest = session['manifest'] as Map? ?? const {};
      setState(() {
        _session = session;
        _id.text = manifest['model_id']?.toString() ?? '';
        _version.text = manifest['version']?.toString() ?? '1.0.0';
        _name.text = manifest['name']?.toString() ?? '';
        _description.text = manifest['description']?.toString() ?? '';
      });
    } catch (error) {
      if (mounted && revision == _selectionRevision) {
        setState(() => _error = readableError(error));
      }
    } finally {
      if (mounted && revision == _selectionRevision) {
        setState(() => _selecting = false);
      }
    }
  }

  Future<void> _upload() async {
    if (!_form.currentState!.validate() || _source == null) return;
    final isId = LocaleProvider.isIndonesian(context, listen: false);
    setState(() {
      _busy = true;
      _error = null;
      _phase = isId ? 'Menghitung SHA256' : 'Computing SHA256';
      _progress = 0;
    });
    final cancellation = CancelToken();
    _cancel = cancellation;
    void hashing(int value) {
      if (mounted) {
        setState(() {
          _phase = isId ? 'Memverifikasi SHA256' : 'Verifying SHA256';
          _progress = value;
        });
      }
    }

    try {
      final source = _source!;
      var session = _session;
      if (session == null) {
        final digest = await _service.hash(
          source,
          hashing,
          cancellation: cancellation,
        );
        final manifest = <String, dynamic>{
          'schema_version': 1,
          'model_id': _id.text.trim(),
          'version': _version.text.trim(),
          'name': _name.text.trim(),
          'description': _description.text.trim(),
          'framework': 'tensorflow',
          'adapter': 'ginet-tcd-v1',
          'weight_file': source.filename.toLowerCase().endsWith('.h5')
              ? 'model.h5'
              : 'model.keras',
          'sha256': digest,
          'size_bytes': source.length,
          'input': {
            'width': 1024,
            'height': 1024,
            'dtype': 'uint16',
            'time_scalar': 0.5,
          },
        };
        final identity = jsonEncode(manifest);
        if (_creationManifest != identity) {
          _creationManifest = identity;
          _creationKey = ModelUploadService.creationKey();
        }
        session = await _service.control('/admin/model-uploads', 'POST', {
          ...manifest,
          'creation_key': _creationKey,
        });
        if (mounted) {
          setState(() {
            _session = session;
            _selectedId = session!['id'] as int;
          });
        }
        await _reload();
      }
      final done = await _service.upload(source, session, hashing, (value) {
        if (mounted) {
          setState(() {
            _phase = isId
                ? 'Mengunggah langsung ke TUF'
                : 'Uploading directly to TUF';
            _progress = value;
          });
        }
      }, cancellation: cancellation);
      if (mounted) {
        setState(() {
          _session = done;
          _phase = isId ? 'Upload selesai' : 'Upload completed';
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = readableError(error));
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _cancel = null;
        });
      }
    }
  }

  Future<void> _action(String action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final session = await _service.control(
        '/admin/model-uploads/${_session!['id']}/$action',
        'POST',
        {},
      );
      if (mounted) setState(() => _session = session);
      await _reload();
      if (const {'publish', 'activate', 'deactivate', 'cancel'}.contains(action)) {
        widget.onChanged?.call();
      }
    } catch (error) {
      if (mounted) setState(() => _error = readableError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _synchronize() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _service.control('/admin/model-uploads/sync', 'POST', {});
      await _reload();
      widget.onChanged?.call();
    } catch (error) {
      if (mounted) setState(() => _error = readableError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _button(String label, String action) => OutlinedButton(
    onPressed: _busy || _selecting ? null : () => _action(action),
    child: Text(label),
  );

  @override
  Widget build(BuildContext context) {
    String tr(String id, String en) =>
        LocaleProvider.tr(context, id: id, en: en);
    final state = _session?['state'];
    final published = _session?['published'] == true;
    final running = _session?['operation'] != null;
    final sessions = [
      ..._sessions,
      if (_selectedId != null && !_sessions.any((s) => s['id'] == _selectedId))
        _session ??
            {
              'id': _selectedId,
              'manifest': {
                'model_id': tr('Sesi #$_selectedId', 'Session #$_selectedId'),
                'version': '',
              },
            },
    ];
    return Padding(
      padding: EdgeInsets.all(widget.embedded ? 16 : 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            tr('Upload bobot model ke TUF', 'Upload model weights to TUF'),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          Text(
            tr(
              '.h5 / .keras · adapter GINet TC-D · publikasi & aktivasi terpisah.',
              '.h5 / .keras · GINet TC-D adapter · publish & activate separately.',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _query,
            maxLength: 80,
            decoration: InputDecoration(
              labelText: tr(
                'Cari sesi model / versi',
                'Search model session / version',
              ),
              isDense: true,
            ),
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  minimumSize: const Size(0, 34),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: _busy || _listing
                    ? null
                    : () {
                        _search = _query.text;
                        _reload(page: 1);
                      },
                child: Text(
                  tr('Cari sesi', 'Search sessions'),
                  style: const TextStyle(fontSize: 12),
                ),
              ),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  minimumSize: const Size(0, 34),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: _busy || _listing || _page <= 1
                    ? null
                    : () => _reload(page: _page - 1),
                child: Text(
                  tr('Sesi sebelumnya', 'Previous sessions'),
                  style: const TextStyle(fontSize: 12),
                ),
              ),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  minimumSize: const Size(0, 34),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: _busy || _listing || _page >= _lastPage
                    ? null
                    : () => _reload(page: _page + 1),
                child: Text(
                  tr('Sesi berikutnya', 'Next sessions'),
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            tr('Halaman $_page / $_lastPage', 'Page $_page / $_lastPage'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            key: ValueKey(_selectedId),
            initialValue: _selectedId,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: tr('Sesi tersimpan', 'Saved sessions'),
            ),
            items: [
              DropdownMenuItem<int>(
                value: null,
                child: Text(tr('Versi baru', 'New version')),
              ),
              ...sessions.map(
                (s) => DropdownMenuItem<int>(
                  value: s['id'] as int,
                  child: Text(
                    '${s['manifest']['model_id']} / ${s['manifest']['version']}',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ],
            onChanged: _busy ? null : _select,
          ),
          if (_selecting)
            Text(tr('Memuat sesi terpilih…', 'Loading selected session…')),
          const SizedBox(height: 16),
          if (kIsWeb)
            Text(
              tr(
                'Upload bobot dinonaktifkan pada Flutter Web karena picker memuat seluruh file ke memori. Gunakan portal Next.js atau aplikasi native untuk upload dan resume. Pengelolaan sesi tetap tersedia.',
                'Weight upload is disabled on Flutter Web because the browser picker buffers whole files into RAM. Use the Next.js portal or native app for uploads and resume. Session controls remain available.',
              ),
            ),
          if (!kIsWeb)
            Form(
              key: _form,
              child: Column(
                children: [
                  TextFormField(
                    controller: _name,
                    readOnly: _session != null,
                    maxLength: 160,
                    onChanged: (v) {
                      if (!_slugTouched && _session == null) {
                        _id.text = _toModelSlug(v);
                      }
                    },
                    decoration: InputDecoration(
                      labelText: tr('Nama tampilan', 'Display name'),
                    ),
                    validator: (v) => (v ?? '').trim().isEmpty
                        ? LocaleProvider.tr(
                            context,
                            id: 'Nama diperlukan.',
                            en: 'Name is required.',
                            listen: false,
                          )
                        : null,
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _id,
                    readOnly: _session != null,
                    onChanged: (_) => _slugTouched = true,
                    decoration: InputDecoration(
                      labelText: tr('ID model (slug)', 'Model ID (slug)'),
                    ),
                    validator: (v) =>
                        RegExp(r'^[a-z0-9]+(?:-[a-z0-9]+)*$').hasMatch(v ?? '')
                        ? null
                        : LocaleProvider.tr(
                            context,
                            id: 'Gunakan huruf kecil, angka, dan tanda hubung.',
                            en: 'Use lowercase letters, numbers, and hyphens.',
                            listen: false,
                          ),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _version,
                    readOnly: _session != null,
                    decoration: InputDecoration(
                      labelText: tr('Versi (1.0.0)', 'Version (1.0.0)'),
                    ),
                    validator: (v) =>
                        RegExp(
                          r'^(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)$',
                        ).hasMatch(v ?? '')
                        ? null
                        : LocaleProvider.tr(
                            context,
                            id: 'Gunakan versi seperti 1.0.0.',
                            en: 'Use semantic version such as 1.0.0.',
                            listen: false,
                          ),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _description,
                    readOnly: _session != null,
                    maxLength: 4000,
                    maxLines: 2,
                    decoration: InputDecoration(
                      labelText: tr('Deskripsi', 'Description'),
                    ),
                  ),
                  if (_session == null ||
                      ['uploading', 'uploaded'].contains(state)) ...[
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: _busy || _selecting ? null : _pick,
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                        ),
                        icon: const Icon(Icons.upload_file_rounded, size: 17),
                        label: Text(
                          _source?.filename ??
                              tr(
                                'Pilih file bobot untuk upload / resume',
                                'Choose weight file to upload / resume',
                              ),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        onPressed: _busy || _selecting || _source == null
                            ? null
                            : _upload,
                        style: ElevatedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                        ),
                        icon: const Icon(Icons.verified_outlined, size: 17),
                        label: Text(
                          tr(
                            'Verifikasi SHA256 & upload',
                            'Verify SHA256 & upload',
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          if (_phase.isNotEmpty) ...[
            Text(
              '$_phase · $_progress%',
              semanticsLabel: tr(
                '$_phase $_progress persen',
                '$_phase $_progress percent',
              ),
            ),
            LinearProgressIndicator(value: _progress / 100),
          ],
          if (_session != null)
            Text(
              'Status: $state${running ? tr(' · ${_session!['operation']} sedang berjalan', ' · ${_session!['operation']} running') : ''}',
            ),
          if (_session?['last_error'] != null)
            Text(
              tr(
                'Operasi belum berhasil: ${_session!['last_error']}',
                'Operation failed: ${_session!['last_error']}',
              ),
            ),
          if (_error != null)
            Semantics(
              liveRegion: true,
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (_cancel != null)
                TextButton(
                  onPressed: () => _cancel?.cancel(),
                  child: Text(tr('Jeda upload', 'Pause upload')),
                ),
              if (!running) ...[
                if (state == 'uploaded')
                  _button(
                    tr('Validasi manifest & format', 'Validate manifest & format'),
                    'finalize',
                  ),
                if (state == 'ready_for_test')
                  _button(
                    tr('Uji kompatibilitas GPU', 'Test GPU compatibility'),
                    'test',
                  ),
                if (state == 'ready_for_activate' && !published)
                  _button(
                    tr('Publikasikan nonaktif', 'Publish inactive'),
                    'publish',
                  ),
                if (state == 'ready_for_activate' && published)
                  _button(tr('Aktifkan versi', 'Activate version'), 'activate'),
                if (state == 'active')
                  _button(
                    tr('Nonaktifkan versi', 'Deactivate version'),
                    'deactivate',
                  ),
                if (_session != null &&
                    !published &&
                    !['cancelled', 'failed'].contains(state))
                  _button(tr('Batalkan sesi', 'Cancel session'), 'cancel'),
              ],
              TextButton(
                onPressed: _busy || _selecting
                    ? null
                    : () async {
                        await _synchronize();
                        widget.onChanged?.call();
                      },
                child: Text(tr('Sinkronisasi GPU', 'Sync GPU')),
              ),
              if (!widget.embedded)
                TextButton(
                  onPressed: _busy || _selecting
                      ? null
                      : () => Navigator.pop(context),
                  child: Text(tr('Tutup', 'Close')),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
