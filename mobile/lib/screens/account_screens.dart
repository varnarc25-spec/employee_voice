import "package:flutter/material.dart";
import "package:url_launcher/url_launcher.dart";

import "../core/widgets.dart";
import "../main.dart";

class AlertsScreen extends StatefulWidget {
  const AlertsScreen({super.key});

  @override
  State<AlertsScreen> createState() => _AlertsScreenState();
}

class _AlertsScreenState extends State<AlertsScreen> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _items = [];
  bool _replies = true;
  bool _announcements = true;
  bool _polls = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final state = AppScope.of(context);
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final body = await state.client.get("/api/v1/notifications", bearer: state.access);
      final prefs = await state.client.get("/api/v1/me/notification-preferences", bearer: state.access);
      if (mounted) {
        setState(() {
          _items = (body["items"] as List? ?? []).cast<Map<String, dynamic>>();
          _replies = prefs["repliesEnabled"] == true;
          _announcements = prefs["announcementsEnabled"] == true;
          _polls = prefs["pollDeadlinesEnabled"] == true;
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _savePrefs() async {
    final state = AppScope.of(context);
    await state.client.put("/api/v1/me/notification-preferences", {
      "repliesEnabled": _replies,
      "announcementsEnabled": _announcements,
      "pollDeadlinesEnabled": _polls,
    }, bearer: state.access);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("Alerts")),
      body: StatusBody(
        loading: _loading,
        error: _error,
        onRetry: _load,
        empty: false,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const NoticeBanner("Push previews stay generic. They do not include post text or organizing-interest details."),
            SwitchListTile(value: _replies, onChanged: (value) => setState(() => _replies = value), title: const Text("Replies")),
            SwitchListTile(value: _announcements, onChanged: (value) => setState(() => _announcements = value), title: const Text("Announcements")),
            SwitchListTile(value: _polls, onChanged: (value) => setState(() => _polls = value), title: const Text("Poll deadlines")),
            Align(alignment: Alignment.centerLeft, child: FilledButton(onPressed: _savePrefs, child: const Text("Save alert settings"))),
            const SizedBox(height: 16),
            if (_items.isEmpty) const Text("No alerts yet."),
            for (final item in _items) ListTile(title: Text(item["title"] as String? ?? "Update"), subtitle: Text(item["body"] as String? ?? "")),
          ],
        ),
      ),
    );
  }
}

class VerificationScreen extends StatefulWidget {
  const VerificationScreen({super.key});

  @override
  State<VerificationScreen> createState() => _VerificationScreenState();
}

class _VerificationScreenState extends State<VerificationScreen> {
  final _workEmail = TextEditingController();
  final _employer = TextEditingController();
  final _note = TextEditingController();
  String _status = "unverified";
  bool _loading = true;

  @override
  void dispose() {
    _workEmail.dispose();
    _employer.dispose();
    _note.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final state = AppScope.of(context);
    final me = await state.client.get("/api/v1/me/verification", bearer: state.access);
    if (mounted) {
      setState(() {
        _status = me["status"] as String? ?? "unverified";
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text("Verification")),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text("Status: $_status"),
                const SizedBox(height: 12),
                const NoticeBanner("A matching work-email domain is one check. It does not prove that you currently work there."),
                TextField(controller: _workEmail, decoration: const InputDecoration(labelText: "Work email", border: OutlineInputBorder())),
                const SizedBox(height: 8),
                FilledButton(
                  onPressed: () async {
                    await state.client.post("/api/v1/me/verification/work-email", {"email": _workEmail.text.trim()}, bearer: state.access);
                    await _load();
                  },
                  child: const Text("Send work-email check"),
                ),
                const SizedBox(height: 16),
                TextField(controller: _employer, decoration: const InputDecoration(labelText: "Employer, for the reviewer only", border: OutlineInputBorder())),
                const SizedBox(height: 8),
                TextField(controller: _note, minLines: 3, maxLines: 5, decoration: const InputDecoration(labelText: "Note for a reviewer", border: OutlineInputBorder())),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: () async {
                    await state.client.post("/api/v1/me/verification/manual", {"employerName": _employer.text.trim(), "note": _note.text.trim()}, bearer: state.access);
                    await _load();
                  },
                  child: const Text("Ask for manual review"),
                ),
              ],
            ),
    );
  }
}

class GuidelinesScreen extends StatefulWidget {
  const GuidelinesScreen({super.key, this.initialSlug = "guidelines"});

  final String initialSlug;

  @override
  State<GuidelinesScreen> createState() => _GuidelinesScreenState();
}

class _GuidelinesScreenState extends State<GuidelinesScreen> {
  String _text = "";
  bool _loading = true;
  String? _error;
  late String _slug = widget.initialSlug;
  List<Map<String, dynamic>> _logos = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load(_slug));
  }

  Widget _dataSources() {
    final state = AppScope.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text("Data sources", style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        const Text("Explore India, directories, and government scheme links use public portals. These marks identify those sources. Opening one leaves this app."),
        const SizedBox(height: 16),
        if (_logos.isEmpty) const Text("No source logos are published yet."),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final logo in _logos)
              Material(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () {
                    final link = logo["linkUrl"] as String?;
                    if (link != null) launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication);
                  },
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Image.network(
                      "${state.client.baseUrl}${logo["imageUrl"]}",
                      height: 48,
                      fit: BoxFit.contain,
                      semanticLabel: logo["altText"] as String? ?? logo["title"] as String? ?? "Portal logo",
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Future<void> _load(String slug) async {
    final state = AppScope.of(context);
    setState(() {
      _slug = slug;
      _loading = true;
      _error = null;
    });
    try {
      if (slug == "sources") {
        final logoBody = await state.client.get("/api/v1/portal-logos", bearer: state.access);
        if (mounted) {
          setState(() => _logos = (logoBody["items"] as List? ?? []).cast<Map<String, dynamic>>());
        }
        return;
      }
      final body = await state.client.get("/api/v1/legal/$slug");
      if (mounted) setState(() => _text = body["body"] as String? ?? "");
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("Guidelines")),
      body: Column(
        children: [
          Wrap(
            spacing: 8,
            children: [
              TextButton(onPressed: () => _load("guidelines"), child: const Text("Guidelines")),
              TextButton(onPressed: () => _load("sources"), child: const Text("Data sources")),
              TextButton(onPressed: () => _load("privacy"), child: const Text("Privacy")),
              TextButton(onPressed: () => _load("terms"), child: const Text("Terms")),
              TextButton(onPressed: () => _load("appeals"), child: const Text("Appeals")),
            ],
          ),
          Expanded(
            child: StatusBody(
              loading: _loading,
              error: _error,
              onRetry: () => _load(_slug),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: _slug == "sources" ? _dataSources() : Text(_text),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
