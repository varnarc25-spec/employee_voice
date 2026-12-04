import "package:flutter/material.dart";
import "package:go_router/go_router.dart";

import "../core/widgets.dart";
import "calculators.dart";
import "finance_store.dart";
import "tax_rules.dart";

String? _assistanceLabel(String id) {
  const labels = {
    "TAX-01": "Need help filing this return?",
    "TAX-02": "Need help choosing the right tax regime?",
    "TAX-03": "Need help reconciling this TDS?",
    "TAX-04": "Want these HRA figures reviewed?",
    "TAX-06": "Need help with this refund estimate?",
    "TAX-10": "Want these home-loan deductions reviewed?",
    "TAX-12": "Want the NPS tax treatment reviewed?",
    "SAL-01": "Want this take-home figure checked against your tax?",
    "SAL-02": "Want help understanding how this CTC is taxed?",
    "SAL-03": "Want this hike reflected in an annual tax plan?",
  };
  return labels[id];
}

class CalculatorPage extends StatefulWidget {
  const CalculatorPage({super.key, required this.calc});
  final CalcDef calc;

  @override
  State<CalculatorPage> createState() => _CalculatorPageState();
}

class _CalculatorPageState extends State<CalculatorPage> {
  late final Map<String, TextEditingController> _fields;

  @override
  void initState() {
    super.initState();
    _fields = {
      for (final field in widget.calc.fields) field.key: TextEditingController(text: field.initial == 0 ? "" : "${field.initial.round()}"),
    };
    FinanceStore.instance.touch(widget.calc.id);
  }

  @override
  void dispose() {
    for (final controller in _fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Map<String, double> get _input {
    return {
      for (final field in widget.calc.fields) field.key: double.tryParse(_fields[field.key]!.text.replaceAll(",", "")) ?? 0,
    };
  }

  @override
  Widget build(BuildContext context) {
    final result = widget.calc.run(_input);
    final fav = FinanceStore.instance.favourites.contains(widget.calc.id);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.calc.name),
        actions: [
          IconButton(
            tooltip: fav ? "Remove favourite" : "Favourite",
            onPressed: () async {
              await FinanceStore.instance.toggleFavourite(widget.calc.id);
              setState(() {});
            },
            icon: Icon(fav ? Icons.star : Icons.star_border),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(widget.calc.summary, style: Theme.of(context).textTheme.bodyMedium),
          Text(widget.calc.verified, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 12),
          const NoticeBanner("Private figures stay on this phone. This is not a filed return or investment advice."),
          for (final field in widget.calc.fields)
            TextField(
              controller: _fields[field.key],
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: field.label),
              onChanged: (_) => setState(() {}),
            ),
          const SizedBox(height: 16),
          Text(result.primary, style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 8),
          for (final line in result.lines) Text(line),
          const SizedBox(height: 12),
          Text(result.notes),
          if (result.source.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text("Source: ${result.source}")),
          if (_assistanceLabel(widget.calc.id) != null) ...[
            const SizedBox(height: 16),
            Text(_assistanceLabel(widget.calc.id)!),
            const Text("Optional. The figures above stay on this phone unless you choose to share the headline."),
            OutlinedButton(
              onPressed: () => context.push("/tax-centre?kind=calculator&result=${Uri.encodeComponent(result.primary)}"),
              child: const Text("Request professional assistance"),
            ),
          ],
          for (final rule in TaxRulesStore.instance.items)
            if (rule.notes.isNotEmpty)
              Padding(padding: const EdgeInsets.only(top: 8), child: Text("${rule.fyLabel} ${rule.regime}: ${rule.notes}")),
        ],
      ),
    );
  }
}
