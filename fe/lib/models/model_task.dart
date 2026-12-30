/// What kind of data a model reads, and therefore what its upload means.
///
/// The researcher picks a model; everything that differs between the two kinds
/// — which files are accepted, what the result is compared with, what the
/// screens call it — follows from this one value.
enum ModelTask {
  /// Numbered CT images; the model draws the frames missing between them.
  frames('frame_interpolation', 'frames.zip'),

  /// Whole sinograms; the model fills the projection rows missing inside each.
  sinogram('sinogram_restoration', 'sinogram.zip');

  const ModelTask(this.wireName, this.archiveName);

  /// The value the API uses.
  final String wireName;

  /// Name of the ZIP built from loose `.tif` files.
  final String archiveName;

  /// An API older than this app sends nothing, and every model then read
  /// frames, so anything unknown means [frames].
  static ModelTask parse(Object? value) =>
      value == sinogram.wireName ? sinogram : frames;

  bool get isSinogram => this == sinogram;

  String label({required bool isId}) => switch (this) {
    frames => isId
        ? 'Citra CT (sinar-X / neutron)'
        : 'CT images (X-ray / neutron)',
    sinogram => isId ? 'Sinogram Gamma CT' : 'Gamma CT sinograms',
  };

  /// What a dataset must look like, in the words shown before uploading.
  List<String> rules({required bool isId}) => switch (this) {
    frames =>
      isId
          ? const [
              'Arsip .zip berisi citra .tif / .tiff, atau pilih beberapa frame .tif langsung',
              'Minimal dua frame bernomor berurutan (mis. frame_001.tif dan frame_005.tif)',
              'Tanpa batas ukuran berkas tetap (chunk 32 MiB otomatis mendukung resume)',
            ]
          : const [
              'A .zip archive of .tif / .tiff images, or select multiple .tif frames directly',
              'At least two numbered frames (e.g. frame_001.tif and frame_005.tif)',
              'No fixed file size cap (32 MiB resumable chunks)',
            ],
    sinogram =>
      isId
          ? const [
              'Satu atau beberapa sinogram .tif, atau satu arsip .zip',
              'TIFF grayscale 16-bit, lebar 64–256 piksel, satu baris untuk satu proyeksi',
              'Baris yang hilang dibiarkan kosong (satu nilai yang sama di seluruh baris)',
              'Celah di atas 15% tinggi gambar diberi peringatan, di atas 30% ditolak',
            ]
          : const [
              'One or more .tif sinograms, or one .zip archive',
              '16-bit grayscale TIFF, 64–256 pixels wide, one row per projection',
              'Leave missing rows blank (a single value across the whole row)',
              'Gaps above 15% of the image height are flagged, above 30% refused',
            ],
  };
}

/// How far the object was turned while a sinogram was recorded.
enum ScanType {
  /// Let the model server work it out.
  auto('auto'),
  half('180'),
  full('360');

  const ScanType(this.wireName);

  /// The value the API uses.
  final String wireName;

  /// Null for anything unknown, including runs made before this was recorded.
  static ScanType? parse(Object? value) {
    for (final type in values) {
      if (type.wireName == value) return type;
    }
    return null;
  }

  String label({required bool isId}) => switch (this) {
    auto => isId ? 'Otomatis' : 'Automatic',
    half => isId ? '180° (setengah putaran)' : '180° (half turn)',
    full => isId ? '360° (satu putaran penuh)' : '360° (full turn)',
  };
}
