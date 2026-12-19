import 'package:flutter/material.dart';

import '../../services/api_client.dart';
import '../../services/locale_provider.dart';
import '../../services/message_service.dart';
import '../../theme/app_theme.dart';

/// Opens the sign-in-page support form.
///
/// Kept separate from the in-app thread because the sender here is by
/// definition not signed in: they have to say who they are, and the answer
/// comes back by email rather than in the app.
Future<void> showPublicMessageSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppTheme.surface,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
    builder: (_) => const PublicMessageSheet(),
  );
}

class PublicMessageSheet extends StatefulWidget {
  const PublicMessageSheet({super.key});

  @override
  State<PublicMessageSheet> createState() => _PublicMessageSheetState();
}

class _PublicMessageSheetState extends State<PublicMessageSheet> {
  final MessageService _service = MessageService();
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();

  final TextEditingController _name = TextEditingController();
  final TextEditingController _email = TextEditingController();
  final TextEditingController _body = TextEditingController();

  bool _sending = false;
  String? _error;
  String? _done;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;

    setState(() {
      _sending = true;
      _error = null;
    });

    try {
      final message = await _service.sendPublic(
        name: _name.text.trim(),
        email: _email.text.trim(),
        body: _body.text.trim(),
      );

      if (!mounted) return;
      setState(() {
        _sending = false;
        _done = message;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: SingleChildScrollView(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: _done != null ? _buildDone(context) : _buildForm(context),
        ),
      ),
    );
  }

  /// Resolved while the element is certainly alive.
  ///
  /// `Navigator.pop(context)` looks the ancestor up *at tap time*, and a sheet
  /// that is already on its way out has a defunct element by then — the lookup
  /// throws "Null check operator used on a null value" instead of closing.
  /// Caught on a real device, from the CANCEL button. Holding the state is
  /// safe: the Navigator outlives every sheet it shows.
  Widget _buildDone(BuildContext context) {
    final navigator = Navigator.of(context);
    String tr(String id, String en) =>
        LocaleProvider.trFallbackEn(context, id: id, en: en);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 12),
        const Icon(Icons.check_circle_outline, size: 44, color: AppTheme.success),
        const SizedBox(height: 16),
        Text(
          tr('Terkirim', 'Sent'),
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 8),
        Text(
          _done!,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 20),
        ElevatedButton(
          onPressed: navigator.maybePop,
          child: Text(tr('TUTUP', 'CLOSE')),
        ),
      ],
    );
  }

  Widget _buildForm(BuildContext context) {
    // Same reason as _buildDone: resolved now, not at tap time.
    final navigator = Navigator.of(context);
    String tr(String id, String en) =>
        LocaleProvider.trFallbackEn(context, id: id, en: en);

    return Form(
      key: _formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            tr('Dukungan IT', 'IT Support'),
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 4),
          Text(
            tr(
              'Tidak bisa masuk atau menemukan kendala? Tulis pesan di sini dan administrator akan membalas melalui email.',
              'Cannot sign in, or something is broken? Write it here and an administrator will answer by email.',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 20),

          TextFormField(
            controller: _name,
            decoration: InputDecoration(
              labelText: tr('Nama Anda', 'Your name'),
            ),
            validator: (v) => (v == null || v.trim().isEmpty)
                ? LocaleProvider.trFallbackEn(
                    context,
                    id: 'Nama wajib diisi',
                    en: 'Name is required',
                    listen: false,
                  )
                : null,
          ),
          const SizedBox(height: 16),

          TextFormField(
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            decoration: InputDecoration(
              labelText: tr('Email untuk balasan', 'Email we should reply to'),
            ),
            validator: (v) {
              if (v == null || v.trim().isEmpty) {
                return LocaleProvider.trFallbackEn(
                  context,
                  id: 'Email wajib diisi',
                  en: 'Email is required',
                  listen: false,
                );
              }
              if (!v.contains('@') || !v.contains('.')) {
                return LocaleProvider.trFallbackEn(
                  context,
                  id: 'Masukkan alamat email yang valid',
                  en: 'Enter a valid email address',
                  listen: false,
                );
              }
              return null;
            },
          ),
          const SizedBox(height: 16),

          TextFormField(
            controller: _body,
            minLines: 3,
            maxLines: 6,
            decoration: InputDecoration(
              labelText: tr('Kendala yang dialami', 'What is happening?'),
              hintText: tr(
                'Langkah yang dilakukan, kendala yang muncul, dan pesan galat jika ada',
                'What you did, what happened, and any error message',
              ),
            ),
            validator: (v) => (v == null || v.trim().isEmpty)
                ? LocaleProvider.trFallbackEn(
                    context,
                    id: 'Jelaskan kendala Anda',
                    en: 'Describe the problem',
                    listen: false,
                  )
                : null,
          ),

          if (_error != null) ...[
            const SizedBox(height: 14),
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

          const SizedBox(height: 20),
          Row(
            children: [
              TextButton(
                onPressed: navigator.maybePop,
                child: Text(tr('BATAL', 'CANCEL')),
              ),
              const Spacer(),
              ElevatedButton(
                onPressed: _sending ? null : _submit,
                child: _sending
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Text(tr('KIRIM', 'SEND')),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
