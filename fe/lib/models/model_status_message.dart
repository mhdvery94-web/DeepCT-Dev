/// What a researcher is told when a model cannot be used.
///
/// The health checker writes two things: its own words in
/// `health_check_error` — "Tunnel is not running (ERR_NGROK_3200)",
/// "Endpoint unreachable (HTTP 502)" — and a code in `health_check_reason`.
/// The words are written for whoever restarts the worker session, which is an
/// administrator; the admin screen still shows them verbatim, because
/// ERR_NGROK_3200 is the only thing that says which failure this is.
///
/// A researcher is not that person. They are trying to find out whether they
/// can upload, and "tunnel" names infrastructure they have no access to. So
/// everything outside the admin screen reads a sentence chosen from the code
/// instead — one place, so the status strip and the upload screen cannot drift
/// apart.
String modelStatusMessage(String? reason, {bool isId = false}) {
  switch (reason) {
    case 'tunnel_down':
      return isId
          ? 'Server model terputus. Minta administrator untuk mengaktifkannya kembali.'
          : 'The model server is disconnected. '
                'Ask an administrator to bring it back.';

    case 'no_endpoint':
      return isId
          ? 'Model ini belum memiliki alamat server. Minta administrator untuk melengkapi konfigurasinya.'
          : 'This model has no server address yet. '
                'Ask an administrator to finish setting it up.';

    case 'slow':
      return isId
          ? 'Server model merespons lambat. Proses prediksi mungkin memakan waktu lebih lama dari biasanya.'
          : 'The model server is answering slowly. '
                'Your job may take longer than usual.';

    case 'model_missing':
      return isId
          ? 'Model ini tidak lagi tersedia pada server model. Minta administrator untuk menyinkronkan katalog model.'
          : 'This model is no longer published by the model server. '
                'Ask an administrator to synchronize the model list.';

    case 'unreachable':
    default:
      return isId
          ? 'Server model tidak merespons. Minta administrator untuk memeriksa statusnya.'
          : 'The model server is not responding. '
                'Ask an administrator to bring it back.';
  }
}

/// The word shown on a model's status badge.
///
/// `trouble` is the database's word and a poor one for a badge: it sits
/// beside a sentence explaining the worker is merely answering slowly, and
/// reads as something far worse. The other two need no translation.
///
/// Anything unrecognised is upper-cased and shown as-is. A status this build
/// has not heard of is worth seeing rather than swallowing.
String modelStatusLabel(String status) =>
    status == 'trouble' ? 'SLOW' : status.toUpperCase();
