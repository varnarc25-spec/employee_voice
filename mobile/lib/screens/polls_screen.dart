import "package:flutter/material.dart";
import "package:go_router/go_router.dart";

import "../core/api_client.dart";
import "../core/app_theme.dart";
import "../main.dart";

class PollsScreen extends StatefulWidget {
  const PollsScreen({super.key});

  @override
  State<PollsScreen> createState() => _PollsScreenState();
}

class _PollsScreenState extends State<PollsScreen> {
  bool _loading = true;
  String? _error;
  String _scope = "";
  String _category = "";
  List<Map<String, dynamic>> _items = [];
  List<Map<String, dynamic>> _categories = [];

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
      final scope = _scope.isEmpty ? "" : "&scope=$_scope";
      final category = _category.isEmpty ? "" : "&category=${Uri.encodeQueryComponent(_category)}";
      final polls = state.client.get("/api/v1/polls?lang=en$scope$category", bearer: state.access);
      final categories = state.client.get("/api/v1/polls/categories", bearer: state.access);
      final results = await Future.wait([polls, categories]);
      if (!mounted) return;
      setState(() {
        _items = (results[0]["items"] as List? ?? []).cast<Map<String, dynamic>>();
        _categories = (results[1]["items"] as List? ?? []).cast<Map<String, dynamic>>();
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _vote(String pollId, String optionId, {Map<String, dynamic>? answer, List<Map<String, dynamic>>? answers}) async {
    final state = AppScope.of(context);
    try {
      final body = answers != null ? {"answers": answers} : answer == null ? {"optionId": optionId} : {"answers": [answer]};
      await state.client.post("/api/v1/polls/$pollId/votes", body, bearer: state.access);
      await _load();
    } on ApiException catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.message)));
    }
  }

  void _privacy() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => const Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 28),
        child: Text("Taking part is stored on your account. The answer is stored in a separate row without your account id. That separation is not cryptographic anonymity. Results stay hidden until the poll closes and at least five people have voted, unless the poll uses a different published rule."),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final featured = _items.where((poll) => poll["featured"] == true).toList();
    final feed = _items.where((poll) => poll["featured"] != true).toList();
    return Scaffold(
      backgroundColor: colors.background,
      floatingActionButton: FloatingActionButton(
        onPressed: () => context.push("/compose?poll=1").then((_) => _load()),
        backgroundColor: Theme.of(context).brightness == Brightness.dark ? colors.saffron : colors.accent,
        foregroundColor: Colors.white,
        child: const Icon(Icons.add),
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text("Polls", style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: colors.text)),
                        Text("Every voice matters.", style: TextStyle(color: colors.secondary)),
                      ],
                    ),
                  ),
                  IconButton(onPressed: _load, icon: const Icon(Icons.search)),
                  IconButton(onPressed: () => context.push("/alerts"), icon: const Icon(Icons.notifications_none)),
                  IconButton(onPressed: _privacy, tooltip: "How we protect your vote", icon: const Icon(Icons.shield_outlined)),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  for (final item in const [["", "For you"], ["national", "National"], ["state", "My state"], ["employees", "Employees"]])
                    Expanded(
                      child: InkWell(
                        onTap: () {
                          setState(() => _scope = item[0]);
                          _load();
                        },
                        child: Column(
                          children: [
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              child: Text(item[1], style: TextStyle(fontWeight: _scope == item[0] ? FontWeight.w700 : FontWeight.w500, color: _scope == item[0] ? colors.accent : colors.secondary)),
                            ),
                            Container(height: 3, color: _scope == item[0] ? colors.saffron : Colors.transparent),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 36,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    _Chip(label: "All", selected: _category.isEmpty, onTap: () { setState(() => _category = ""); _load(); }),
                    for (final category in _categories.take(8))
                      _Chip(
                        label: category["name"] as String? ?? "Category",
                        selected: _category == category["slug"],
                        onTap: () { setState(() => _category = category["slug"] as String); _load(); },
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  _Quick(icon: Icons.how_to_vote_outlined, label: "My votes", onTap: () => _sheet("My votes", "Your participation list is on your account. The selected answer is not stored with your name, so it cannot be shown back.")),
                  _Quick(icon: Icons.bookmark_border, label: "Saved polls", onTap: () => _sheet("Saved polls", "Bookmarks are saved on your account from a poll's bookmark action.")),
                  _Quick(icon: Icons.bar_chart, label: "Results", onTap: () => _sheet("Results", "A result appears after the poll closes and at least five people have voted.")),
                ],
              ),
              if (featured.isNotEmpty) ...[
                const SizedBox(height: 20),
                Text("Featured survey", style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: colors.text)),
                const SizedBox(height: 8),
                _PollCard(poll: featured.first, onVote: _vote),
              ],
              const SizedBox(height: 20),
              Text("Latest polls", style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: colors.text)),
              const SizedBox(height: 8),
              if (_loading) const LinearProgressIndicator(),
              if (_error != null) Text(_error!, style: TextStyle(color: colors.error)),
              if (!_loading && feed.isEmpty && featured.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 32),
                  child: Text("No active polls right now.", style: TextStyle(color: colors.secondary)),
                ),
              for (final poll in feed) _PollCard(poll: poll, onVote: _vote),
            ],
          ),
        ),
      ),
    );
  }

  void _sheet(String title, String body) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Text(body),
        ]),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        onSelected: (_) => onTap(),
        selectedColor: dark ? colors.saffron : colors.accent,
        labelStyle: TextStyle(color: selected ? (dark ? colors.text : Colors.white) : colors.secondary),
      ),
    );
  }
}

class _Quick extends StatelessWidget {
  const _Quick({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Expanded(
      child: Card(
        elevation: 0,
        color: colors.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: colors.border)),
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Column(children: [
              Icon(icon, color: colors.accent),
              const SizedBox(height: 6),
              Text(label, style: TextStyle(fontSize: 12, color: colors.secondary)),
            ]),
          ),
        ),
      ),
    );
  }
}

class _PollCard extends StatefulWidget {
  const _PollCard({required this.poll, required this.onVote});
  final Map<String, dynamic> poll;
  final Future<void> Function(String pollId, String optionId, {Map<String, dynamic>? answer, List<Map<String, dynamic>>? answers}) onVote;

  @override
  State<_PollCard> createState() => _PollCardState();
}

class _PollCardState extends State<_PollCard> {
  String? _selected;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final poll = widget.poll;
    final config = poll["config"] as Map<String, dynamic>?;
    final questions = (config?["questions"] as List? ?? []).cast<Map<String, dynamic>>();
    final question = questions.isEmpty ? null : questions.first;
    final options = question == null ? (poll["options"] as List? ?? []).cast<Map<String, dynamic>>() : (question["options"] as List? ?? []).cast<Map<String, dynamic>>();
    final visible = poll["resultsVisible"] == true;
    final locked = poll["status"] == "closed" || poll["viewerHasVoted"] == true || poll["status"] == "scheduled";
    final results = visible && poll["results"] is List ? (poll["results"] as List).cast<Map<String, dynamic>>() : const <Map<String, dynamic>>[];
    return Card(
      elevation: 0,
      color: colors.card,
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: colors.border)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            CircleAvatar(backgroundColor: const Color(0xFF12345B), child: const Icon(Icons.campaign, color: Colors.white, size: 18)),
            const SizedBox(width: 10),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(poll["authorName"] as String? ?? "Member", style: const TextStyle(fontWeight: FontWeight.w600)),
              Text("${poll["categorySlug"] ?? "General"} · ${poll["audience"] ?? "members"}", style: TextStyle(fontSize: 12, color: colors.secondary)),
            ])),
            Text(poll["status"] as String? ?? "", style: TextStyle(color: colors.success, fontWeight: FontWeight.w600, fontSize: 12)),
          ]),
          const SizedBox(height: 12),
          Text(poll["question"] as String? ?? "", style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: colors.text)),
          const SizedBox(height: 12),
          if (questions.length > 1)
            const Text("Open this survey to answer one question at a time.")
          else if (visible && results.isNotEmpty)
            for (final row in results) ..._bars(row, colors)
          else if (visible)
            for (final option in (poll["options"] as List? ?? []).cast<Map<String, dynamic>>())
              Text("${option["label"]} — ${option["votes"] ?? 0}")
          else
            for (final option in options)
              _Option(
                label: "${option["emoji"] ?? ""} ${option["label"] ?? "Option"}".trim(),
                selected: _selected == option["id"],
                onTap: locked ? null : () => setState(() => _selected = option["id"] as String),
              ),
          if (!visible && questions.length <= 1 && options.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton(
                  onPressed: locked || _selected == null ? null : () => widget.onVote(poll["id"] as String, _selected!, answer: question == null ? null : {"questionKey": question["id"], "optionIds": [_selected]}),
                  child: Text(poll["viewerHasVoted"] == true ? "Vote recorded" : "Submit vote"),
                ),
              ),
            ),
          const SizedBox(height: 10),
          Text(
            poll["participants"] == null ? "Confidential voting · Results after closing" : "${poll["participants"]} participants",
            style: TextStyle(fontSize: 12, color: colors.secondary),
          ),
        ]),
      ),
    );
  }

  List<Widget> _bars(Map<String, dynamic> row, AppColors colors) {
    final options = (row["options"] as List? ?? []).cast<Map<String, dynamic>>();
    if (row["average"] != null) return [Text("Average ${row["average"]} · ${row["respondents"] ?? 0} responses")];
    return [
      for (final option in options)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(option["label"] as String? ?? "")),
              Text("${option["percentOfRespondents"] ?? option["averageRank"] ?? 0}%", style: const TextStyle(fontWeight: FontWeight.w600)),
            ]),
            const SizedBox(height: 4),
            LinearProgressIndicator(value: ((option["percentOfRespondents"] as num?) ?? 0) / 100, minHeight: 8, color: colors.accent, backgroundColor: colors.border),
          ]),
        ),
    ];
  }
}

class _Option extends StatelessWidget {
  const _Option({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: selected ? colors.elevated : colors.card,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: selected ? colors.accent : colors.border),
          ),
          child: Row(children: [
            Icon(selected ? Icons.radio_button_checked : Icons.radio_button_off, color: selected ? colors.accent : colors.secondary),
            const SizedBox(width: 10),
            Expanded(child: Text(label)),
          ]),
        ),
      ),
    );
  }
}
