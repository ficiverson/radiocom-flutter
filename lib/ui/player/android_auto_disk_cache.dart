import 'dart:async';

import 'package:hive/hive.dart';

/// Caché en disco (Hive) do último contido bo de Android Auto.
///
/// Serve para que, mesmo cunha app recén arrancada en segundo plano e sen
/// rede, o coche mostre algo real (do último uso) en vez dun aviso baleiro.
/// Todo é "mellor esforzo": calquera fallo (caixa pechada, datos corruptos,
/// caducados) devolve null e a app segue co fluxo normal.
class AndroidAutoDiskCache {
  static const boxName = 'aa_cache';
  static const maxAge = Duration(days: 7);

  static Box? get _box {
    try {
      return Hive.isBoxOpen(boxName) ? Hive.box(boxName) : null;
    } catch (_) {
      return null;
    }
  }

  /// Le unha entrada. Null se non existe, está corrupta ou caducou.
  static Map<String, dynamic>? read(String key) {
    try {
      final box = _box;
      if (box == null) return null;
      final raw = box.get(key);
      if (raw is! Map) return null;
      final map = _deepCast(raw) as Map<String, dynamic>;
      final savedAt = map['savedAt'];
      if (savedAt is! int) return null;
      final age =
          DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(savedAt));
      if (age > maxAge) return null;
      return map;
    } catch (_) {
      return null;
    }
  }

  /// Garda unha entrada (sen esperar a escritura en disco).
  static void write(String key, Map<String, dynamic> data) {
    try {
      final box = _box;
      if (box == null) return;
      unawaited(box.put(key, <String, dynamic>{
        ...data,
        'savedAt': DateTime.now().millisecondsSinceEpoch,
      }));
    } catch (_) {}
  }

  // Hive devolve Map<dynamic, dynamic> / List<dynamic>: normalízase.
  static dynamic _deepCast(dynamic value) {
    if (value is Map) {
      return value.map((k, v) => MapEntry(k.toString(), _deepCast(v)));
    }
    if (value is List) {
      return value.map(_deepCast).toList();
    }
    return value;
  }
}
