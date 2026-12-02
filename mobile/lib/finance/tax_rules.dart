import "../core/api_client.dart";

class PublishedTaxRule {
  PublishedTaxRule(this.raw);
  final Map<String, dynamic> raw;

  String get fyLabel => raw["fyLabel"] as String? ?? "";
  String get regime => raw["regime"] as String? ?? "";
  String get notes => raw["notes"] as String? ?? "";
  String get sourceName => raw["sourceName"] as String? ?? "";
  String get sourceUrl => raw["sourceUrl"] as String? ?? "";
  double? get standardDeduction => (raw["standardDeduction"] as num?)?.toDouble();
  double? get rebateLimit => (raw["rebateLimit"] as num?)?.toDouble();
  double? get cessPercent => (raw["cessPercent"] as num?)?.toDouble();
  List<(double, double)> get bands {
    final slabs = (raw["slabs"] as List? ?? []).whereType<Map>();
    return [
      for (final slab in slabs) ((slab["upTo"] as num?)?.toDouble() ?? 0, ((slab["ratePercent"] as num?)?.toDouble() ?? 0) / 100),
    ].where((item) => item.$1 > 0).toList();
  }
}

class TaxRulesStore {
  TaxRulesStore._();
  static final TaxRulesStore instance = TaxRulesStore._();
  final items = <PublishedTaxRule>[];

  PublishedTaxRule? forRegime(String regime) {
    for (final item in items) {
      if (item.regime == regime) return item;
    }
    return null;
  }

  Future<void> load(ApiClient client) async {
    try {
      final body = await client.get("/api/v1/tax-rules");
      items
        ..clear()
        ..addAll((body["items"] as List? ?? []).whereType<Map>().map((item) => PublishedTaxRule(item.cast<String, dynamic>())));
    } catch (_) {}
  }
}
