import "dart:convert";

import "package:flutter_secure_storage/flutter_secure_storage.dart";

class FinanceStore {
  FinanceStore._();
  static final FinanceStore instance = FinanceStore._();
  static const _key = "finance_v1";
  final _storage = const FlutterSecureStorage();
  Map<String, dynamic> _data = {};
  final listeners = <void Function()>[];

  Future<void> load() async {
    final raw = await _storage.read(key: _key);
    if (raw == null || raw.isEmpty) {
      _data = {
        "hideAmounts": false,
        "favourites": <String>[],
        "recent": <String>[],
        "profile": <String, dynamic>{},
        "expenses": <dynamic>[],
        "sessions": <dynamic>[],
        "leaves": <dynamic>[],
        "reminders": <dynamic>[],
      };
      return;
    }
    _data = jsonDecode(raw) as Map<String, dynamic>;
  }

  Future<void> _save() async {
    await _storage.write(key: _key, value: jsonEncode(_data));
    for (final listener in List.of(listeners)) {
      listener();
    }
  }

  bool get hideAmounts => _data["hideAmounts"] == true;
  set hideAmounts(bool value) {
    _data["hideAmounts"] = value;
    _save();
  }

  Map<String, dynamic> get profile => Map<String, dynamic>.from(_data["profile"] as Map? ?? {});

  Future<void> updateProfile(Map<String, dynamic> patch) async {
    final next = profile..addAll(patch);
    _data["profile"] = next;
    await _save();
  }

  List<String> get favourites => (_data["favourites"] as List? ?? []).map((item) => "$item").toList();

  Future<void> toggleFavourite(String id) async {
    final items = favourites;
    if (items.contains(id)) {
      items.remove(id);
    } else {
      items.add(id);
    }
    _data["favourites"] = items;
    await _save();
  }

  List<String> get recent => (_data["recent"] as List? ?? []).map((item) => "$item").toList();

  Future<void> touch(String id) async {
    final items = recent.where((item) => item != id).toList();
    items.insert(0, id);
    _data["recent"] = items.take(12).toList();
    await _save();
  }

  List<Map<String, dynamic>> get expenses => (_data["expenses"] as List? ?? []).whereType<Map>().map((item) => item.cast<String, dynamic>()).toList();

  Future<void> addExpense(Map<String, dynamic> row) async {
    final items = expenses..insert(0, row);
    _data["expenses"] = items.take(500).toList();
    await _save();
  }

  Future<void> removeExpense(String id) async {
    _data["expenses"] = expenses.where((item) => item["id"] != id).toList();
    await _save();
  }

  List<Map<String, dynamic>> get sessions => (_data["sessions"] as List? ?? []).whereType<Map>().map((item) => item.cast<String, dynamic>()).toList();

  Future<void> addSession(Map<String, dynamic> row) async {
    _data["sessions"] = (sessions..insert(0, row)).take(200).toList();
    await _save();
  }

  List<Map<String, dynamic>> get leaves => (_data["leaves"] as List? ?? []).whereType<Map>().map((item) => item.cast<String, dynamic>()).toList();

  Future<void> addLeave(Map<String, dynamic> row) async {
    _data["leaves"] = (leaves..insert(0, row)).take(100).toList();
    await _save();
  }

  List<Map<String, dynamic>> records(String key) =>
      (_data[key] as List? ?? []).whereType<Map>().map((item) => item.cast<String, dynamic>()).toList();

  Future<void> addRecord(String key, Map<String, dynamic> row) async {
    _data[key] = (records(key)..insert(0, row)).take(200).toList();
    await _save();
  }

  Future<void> removeRecord(String key, String id) async {
    _data[key] = records(key).where((item) => item["id"] != id).toList();
    await _save();
  }
}
