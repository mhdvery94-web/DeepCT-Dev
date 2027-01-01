import 'package:flutter/material.dart';

import '../models/model_task.dart';
import '../services/locale_provider.dart';
import 'app_dialog.dart';

/// How far the object was turned while the sinograms were recorded.
///
/// Asked before a run starts because the model server only recognises some of
/// the 180° scans by itself, and treating one as 360° costs accuracy.
class ScanTypePicker extends StatelessWidget {
  final ScanType value;
  final ValueChanged<ScanType>? onChanged;

  const ScanTypePicker({super.key, required this.value, this.onChanged});

  @override
  Widget build(BuildContext context) {
    final isId = LocaleProvider.isIndonesian(context);
    final onChanged = this.onChanged;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          isId ? 'Jenis pemindaian' : 'Scan type',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final type in ScanType.values)
              ChoiceChip(
                key: Key('scan-${type.wireName}'),
                label: Text(type.label(isId: isId)),
                selected: type == value,
                onSelected: onChanged == null ? null : (_) => onChanged(type),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          isId
              ? 'Pilih 180° kalau objek hanya diputar setengah putaran. Deteksi otomatis sering tidak mengenalinya.'
              : 'Choose 180° if the object was only turned halfway. Automatic detection often misses this.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

/// Ask for the scan type where there is no room to show the picker. Null means
/// the researcher backed out and nothing should start.
Future<ScanType?> askScanType(BuildContext context) {
  final isId = LocaleProvider.isIndonesian(context, listen: false);
  var chosen = ScanType.auto;

  return showAppAlertDialog<ScanType>(
    context: context,
    title: isId ? 'Jalankan Prediksi' : 'Run Prediction',
    content: StatefulBuilder(
      builder: (context, setState) => ScanTypePicker(
        value: chosen,
        onChanged: (type) => setState(() => chosen = type),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(isId ? 'Batal' : 'Cancel'),
      ),
      ElevatedButton(
        key: const Key('scan-start'),
        onPressed: () => Navigator.pop(context, chosen),
        child: Text(isId ? 'Mulai' : 'Start'),
      ),
    ],
  );
}
