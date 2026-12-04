import "package:flutter/material.dart";

import "../core/api_client.dart";
import "../core/widgets.dart";
import "../main.dart";

class TaxCentreScreen extends StatefulWidget {
  const TaxCentreScreen({super.key, this.kind = "filing", this.resultSummary = ""});
  final String kind;
  final String resultSummary;

  @override
  State<TaxCentreScreen> createState() => _TaxCentreScreenState();
}

class _TaxCentreScreenState extends State<TaxCentreScreen> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _note = TextEditingController();
  bool _loading = true;
  bool _saving = false;
  bool _consent = false;
  bool _share = false;
  String? _error;
  String _consentText = "";
  String _kind = "filing";
  String? _packageId;
  List<Map<String, dynamic>> _packages = [];
  List<String> _checklist = [];
  List<Map<String, dynamic>> _calendar = [];
  List<Map<String, dynamic>> _mine = [];

  @override
  void initState() {
    super.initState();
    _kind = widget.kind;
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final state = AppScope.of(context);
    setState(() { _loading = true; _error = null; });
    try {
      final catalogue = await state.client.get("/api/v1/tax-services/packages", bearer: state.access);
      final leads = await state.client.get("/api/v1/tax-services/leads", bearer: state.access);
      if (!mounted) return;
      setState(() {
        _consentText = catalogue["consent"] as String? ?? "";
        _packages = ((catalogue["items"] as List?) ?? []).whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList();
        _checklist = ((catalogue["checklist"] as List?) ?? []).map((item) => "$item").toList();
        _calendar = ((catalogue["calendar"] as List?) ?? []).whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList();
        _mine = ((leads["items"] as List?) ?? []).whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList();
        _packageId ??= _packages.isEmpty ? null : "${_packages.first["id"]}";
        _loading = false;
      });
    } on ApiException catch (error) {
      if (mounted) setState(() { _error = error.message; _loading = false; });
    }
  }

  Future<void> _send() async {
    final state = AppScope.of(context);
    setState(() { _saving = true; _error = null; });
    try {
      await state.client.post("/api/v1/tax-services/leads", {
        "kind": _kind,
        "packageId": _packageId,
        "contactName": _name.text.trim(),
        "phone": _phone.text.trim(),
        "note": _note.text.trim(),
        "consent": _consent,
        "shareResults": _share && widget.resultSummary.isNotEmpty,
        "resultSummary": _share ? widget.resultSummary : "",
      }, bearer: state.access);
      if (!mounted) return;
      _note.clear();
      setState(() { _consent = false; _share = false; _saving = false; });
      await _load();
    } on ApiException catch (error) {
      if (mounted) setState(() { _error = error.message; _saving = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("Tax Centre")),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const Text("Your personal tax assistant", style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                const Text("Calculate, plan, and ask for help with a return. This is not the Income Tax Department, and it does not file a return by itself."),
                const SizedBox(height: 8),
                const NoticeBanner("Your tax request is separate from community posts and organizing interest. Do not send a PAN, Aadhaar, or a tax-portal password."),
                if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                const SizedBox(height: 12),
                DropdownButton<String>(
                  value: _kind,
                  isExpanded: true,
                  items: const [
                    DropdownMenuItem(value: "assessment", child: Text("Free tax assessment")),
                    DropdownMenuItem(value: "filing", child: Text("ITR filing assistance")),
                    DropdownMenuItem(value: "consultation", child: Text("Talk to a tax professional")),
                    DropdownMenuItem(value: "calculator", child: Text("Review a calculator result")),
                  ],
                  onChanged: (value) => setState(() => _kind = value ?? _kind),
                ),
                for (final pack in _packages)
                  ListTile(
                    selected: _packageId == "${pack["id"]}",
                    title: Text("${pack["name"]} · ${pack["priceLabel"]}"),
                    subtitle: Text("${pack["summary"]}"),
                    trailing: Icon(_packageId == "${pack["id"]}" ? Icons.check_circle : Icons.circle_outlined),
                    onTap: () => setState(() => _packageId = "${pack["id"]}"),
                  ),
                TextField(controller: _name, decoration: const InputDecoration(labelText: "Name")),
                TextField(controller: _phone, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: "Indian mobile number")),
                TextField(controller: _note, maxLines: 3, decoration: const InputDecoration(labelText: "What should the reviewer know?")),
                if (widget.resultSummary.isNotEmpty)
                  CheckboxListTile(
                    value: _share,
                    onChanged: (value) => setState(() => _share = value ?? false),
                    title: const Text("Share this calculator headline"),
                    subtitle: Text(widget.resultSummary),
                  ),
                CheckboxListTile(
                  value: _consent,
                  onChanged: (value) => setState(() => _consent = value ?? false),
                  title: Text(_consentText),
                ),
                FilledButton(
                  onPressed: _saving ? null : _send,
                  child: Text(_saving ? "Sending…" : "Request assistance"),
                ),
                const SizedBox(height: 20),
                const Text("Your requests", style: TextStyle(fontWeight: FontWeight.w700)),
                if (_mine.isEmpty) const Text("None yet."),
                for (final lead in _mine)
                  ListTile(title: Text("${lead["kind"]} · ${lead["status"]}"), subtitle: Text("${lead["packageName"] ?? ""}")),
                const SizedBox(height: 12),
                const Text("Document checklist", style: TextStyle(fontWeight: FontWeight.w700)),
                for (final item in _checklist) Text("• $item"),
                const SizedBox(height: 12),
                const Text("Tax calendar", style: TextStyle(fontWeight: FontWeight.w700)),
                for (final item in _calendar) Text("${item["when"]}: ${item["what"]}"),
              ],
            ),
    );
  }
}
