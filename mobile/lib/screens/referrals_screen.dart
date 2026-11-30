import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:share_plus/share_plus.dart";

import "../core/widgets.dart";
import "../main.dart";

class ReferralsScreen extends StatefulWidget {
  const ReferralsScreen({super.key});

  @override
  State<ReferralsScreen> createState() => _ReferralsScreenState();
}

class _ReferralsScreenState extends State<ReferralsScreen> {
  final _name = TextEditingController();
  bool _loading = true;
  bool _saving = false;
  String? _error;
  String _code = "";
  String _shareText = "";
  List<Map<String, dynamic>> _items = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final body = await AppScope.of(context).client.get("/api/v1/me/referrals", bearer: AppScope.of(context).access);
      if (!mounted) return;
      setState(() {
        _code = body["code"] as String? ?? "";
        _shareText = body["shareText"] as String? ?? "";
        _items = (body["items"] as List? ?? []).whereType<Map>().map((item) => item.cast<String, dynamic>()).toList();
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  Future<void> _invite() async {
    if (_name.text.trim().length < 2) return;
    setState(() => _saving = true);
    try {
      final body = await AppScope.of(context).client.post("/api/v1/me/referrals", {"inviteeLabel": _name.text.trim()}, bearer: AppScope.of(context).access);
      _name.clear();
      await Share.share(body["shareText"] as String? ?? _shareText, subject: "Employee Voice India");
      await _load();
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("Refer friends")),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const NoticeBanner("WhatsApp and SMS do not tell this app who you sent the message to. Name the person here first, then share. Their phone number is not shown on your profile."),
                if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                Text("Your referral ID", style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(child: SelectableText(_code, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: 1))),
                    IconButton(
                      tooltip: "Copy ID",
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: _code));
                        if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Referral ID copied")));
                      },
                      icon: const Icon(Icons.copy),
                    ),
                    IconButton(
                      tooltip: "Share your ID",
                      onPressed: _shareText.isEmpty ? null : () => Share.share(_shareText, subject: "Employee Voice India"),
                      icon: const Icon(Icons.ios_share),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Text("Share with someone", style: Theme.of(context).textTheme.titleMedium),
                TextField(
                  controller: _name,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(labelText: "Name of the person you are inviting"),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _saving ? null : _invite,
                  icon: const Icon(Icons.share_outlined),
                  label: Text(_saving ? "Preparing…" : "Create referral ID and share"),
                ),
                const SizedBox(height: 24),
                Text("People you shared with", style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                if (_items.isEmpty) const Text("No referrals yet."),
                for (final item in _items)
                  Card(
                    child: ListTile(
                      title: Text(item["inviteeLabel"] as String? ?? "Invite"),
                      subtitle: Text(
                        [
                          "Referral ID ${item["referralId"]}",
                          item["status"] == "joined" ? "Joined${item["memberName"] == null ? "" : " as ${item["memberName"]}"}" : "Invited",
                          (item["createdAt"] as String?)?.split("T").first,
                        ].whereType<String>().join(" · "),
                      ),
                      trailing: IconButton(
                        tooltip: "Share this ID again",
                        icon: const Icon(Icons.ios_share_outlined),
                        onPressed: () {
                          final id = item["referralId"] as String? ?? _code;
                          Share.share(_shareText.replaceFirst(_code, id).contains(id) ? "Join me on Employee Voice India.\nReferral ID: $id" : "Join me on Employee Voice India.\nReferral ID: $id", subject: "Employee Voice India");
                        },
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}
