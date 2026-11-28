import "package:flutter/material.dart";
import "package:go_router/go_router.dart";
import "package:url_launcher/url_launcher.dart";

import "../core/widgets.dart";
import "../main.dart";
import "explore_screen.dart";

class MyStateScreen extends StatefulWidget {
  const MyStateScreen({super.key});

  @override
  State<MyStateScreen> createState() => _MyStateScreenState();
}

class _MyStateScreenState extends State<MyStateScreen> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic>? _dashboard;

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
      final body = await state.client.get("/api/v1/me/state-dashboard", bearer: state.access);
      if (mounted) setState(() => _dashboard = body);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _pickState() async {
    final app = AppScope.of(context);
    final rows = await app.client.get("/api/v1/locations/states", bearer: app.access);
    final states = (rows["items"] as List? ?? []).cast<Map<String, dynamic>>();
    if (!mounted) return;
    final chosen = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      builder: (context) => DraggableScrollableSheet(
        expand: false,
        builder: (context, controller) => ListView(
          controller: controller,
          children: [
            const ListTile(title: Text("Choose your state")),
            for (final item in states)
              ListTile(
                title: Text(item["nameEn"] as String? ?? ""),
                onTap: () => Navigator.pop(context, item["lgdCode"] as int),
              ),
          ],
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    await app.client.post("/api/v1/me/home-state", {"stateLgdCode": chosen}, bearer: app.access);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final state = _dashboard?["state"] as Map<String, dynamic>?;
    final counts = _dashboard?["counts"] as Map<String, dynamic>? ?? {};
    final government = _dashboard?["government"] as Map<String, dynamic>?;
    final portal = _dashboard?["portal"] as Map<String, dynamic>?;
    final assemblyLead = _dashboard?["assemblyLead"] as Map<String, dynamic>?;
    final election = _dashboard?["latestElection"] as Map<String, dynamic>?;
    final parties = (election?["parties"] as List? ?? []).cast<Map<String, dynamic>>();
    return Scaffold(
      appBar: AppBar(
        title: const Text("My state"),
        actions: [
          IconButton(onPressed: _pickState, icon: const Icon(Icons.swap_horiz), tooltip: "Change state"),
          IconButton(onPressed: () => context.push("/explore"), icon: const Icon(Icons.search), tooltip: "Explore India"),
          const AlertsAction(),
        ],
      ),
      body: StatusBody(
        loading: _loading,
        error: _error,
        onRetry: _load,
        child: state == null
            ? ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  const NoticeBanner("Choose the state you want to follow. The app does not use your device location."),
                  FilledButton(onPressed: _pickState, child: const Text("Choose a state")),
                ],
              )
            : RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Text(state["name"] as String? ?? "", style: Theme.of(context).textTheme.headlineSmall),
                    Text("${state["kind"]} · India"),
                    const SizedBox(height: 16),
                    Text("State government", style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 8),
                    Card(
                      child: Column(
                        children: [
                          if (government != null)
                            ListTile(
                              title: Text(government["headName"] as String? ?? "Government record"),
                              subtitle: Text([
                                government["headTitle"],
                                government["coalitionName"],
                              ].whereType<String>().where((part) => part.isNotEmpty).join(" · ")),
                            ),
                          if (portal != null)
                            ListTile(
                              title: Text(portal["title"] as String? ?? "Official portal"),
                              subtitle: Text(portal["url"] as String? ?? ""),
                              trailing: const Icon(Icons.open_in_new),
                              onTap: () {
                                final url = portal["url"] as String?;
                                if (url != null) launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
                              },
                            ),
                          if (assemblyLead != null)
                            ListTile(
                              title: Text(assemblyLead["party"] as String? ?? ""),
                              subtitle: Text("Largest party in the ${assemblyLead["year"]} assembly results · ${assemblyLead["seats"]} seats"),
                            ),
                          if (government == null && portal == null && assemblyLead == null)
                            const ListTile(title: Text("No government record on file")),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        _Stat("${counts["assemblySeats"] ?? 0}", "Assembly seats on file"),
                        _Stat("${counts["lokSabhaSeats"] ?? 0}", "Lok Sabha seats"),
                        _Stat(election?["termYears"] == null ? "—" : "${election!["termYears"]} years", "Assembly term"),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Text("Explore your state", style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 8),
                    GridView.count(
                      crossAxisCount: 4,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      children: [
                        _Tile(Icons.how_to_vote_outlined, "Elections", () => _section("Elections", election == null ? "No constituency results are stored for this state." : "${election["name"]}\n\n${parties.map((row) => "${row["abbreviation"] ?? row["name"]}: ${row["seats"]}").join("\n")}")),
                        _Tile(Icons.flag_outlined, "Parties", () => _section("Parties", parties.isEmpty ? "No published party seat list for this state." : parties.map((row) => "${row["abbreviation"] ?? row["name"]}: ${row["seats"]}").join("\n"))),
                        _Tile(Icons.menu_book_outlined, "Manifestos", () => _section("Manifestos", "No published manifesto is on file.")),
                        _Tile(Icons.card_giftcard_outlined, "Benefits", () => _openScheme()),
                        _Tile(Icons.account_balance_outlined, "Schemes", () => _openScheme()),
                        _Tile(Icons.bar_chart_outlined, "Budget", () => _section("Budget", "No published budget figure is on file.")),
                        _Tile(Icons.receipt_long_outlined, "Tax filing", () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const IncomeTaxScreen()))),
                        _Tile(Icons.groups_outlined, "Leaders", () => _section("Leaders", _leaderSummary(government, assemblyLead))),
                        _Tile(Icons.map_outlined, "Districts", () => _section("Districts", "${counts["districts"] ?? 0} districts are on the LGD list.")),
                      ],
                    ),
                    const SizedBox(height: 16),
                    _IncomeTaxCard(summary: _dashboard?["incomeTax"] as Map<String, dynamic>?),
                    const SizedBox(height: 16),
                    Text("Latest election results", style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 8),
                    if (election == null || parties.isEmpty)
                      const Card(child: ListTile(title: Text("No published seat totals"), subtitle: Text("Results appear here after a sourced record is reviewed.")))
                    else
                      _SeatCard(election: election, parties: parties),
                    const SizedBox(height: 16),
                    _BenefitsSection(
                      stateName: state["name"] as String? ?? "this state",
                      schemes: (_dashboard?["schemes"] as List? ?? []).cast<Map<String, dynamic>>(),
                    ),
                    const SizedBox(height: 16),
                    Text("Discover ${state["name"]}", style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        ActionChip(label: Text("Places (${counts["places"] ?? 0})"), onPressed: () => _openExplore("places")),
                        ActionChip(label: Text("Food (${counts["dishes"] ?? 0})"), onPressed: () => _openExplore("dishes")),
                        ActionChip(label: Text("Products (${counts["products"] ?? 0})"), onPressed: () => _openExplore("products")),
                        ActionChip(label: const Text("Facts"), onPressed: () => _openExplore("facts")),
                      ],
                    ),
                  ],
                ),
              ),
      ),
    );
  }

  String _leaderSummary(Map<String, dynamic>? government, Map<String, dynamic>? assemblyLead) {
    final head = government?["headName"] as String?;
    if (head != null && head.isNotEmpty) return head;
    if (assemblyLead != null) {
      return "${assemblyLead["party"]} won the most seats in the ${assemblyLead["year"]} assembly results (${assemblyLead["seats"]}). No reviewed head of government is on file.";
    }
    return "No reviewed leader is on file.";
  }

  void _openExplore(String section) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => ExploreScreen(mine: true, initialSection: section)));
  }

  Future<void> _openScheme() async {
    final url = _dashboard?["schemeUrl"] as String?;
    if (url == null) {
      _section("Schemes", "No official scheme link is stored for this state.");
      return;
    }
    await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  }

  void _section(String title, String body) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => Scaffold(
        appBar: AppBar(title: Text(title)),
        body: Padding(padding: const EdgeInsets.all(16), child: Text(body)),
      ),
    ));
  }
}

class _BenefitsSection extends StatelessWidget {
  const _BenefitsSection({required this.stateName, required this.schemes});

  final String stateName;
  final List<Map<String, dynamic>> schemes;

  @override
  Widget build(BuildContext context) {
    final preview = schemes.take(4).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(child: Text("Government benefits & promises", style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600))),
            if (schemes.length > preview.length)
              TextButton(onPressed: () => _openAll(context), child: const Text("View all")),
          ],
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.account_balance_outlined),
          title: const Text("Welfare schemes & benefits"),
          subtitle: Text(schemes.isEmpty ? "No schemes are stored for $stateName." : "${schemes.length} schemes stored for $stateName."),
        ),
        for (final scheme in preview)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(scheme["name"] as String? ?? ""),
            subtitle: Text([
              scheme["department"] as String? ?? "",
              ((scheme["categories"] as List?) ?? []).join(", "),
            ].where((part) => part.isNotEmpty).join(" · ")),
            trailing: const Icon(Icons.open_in_new, size: 18),
            onTap: () {
              final url = scheme["url"] as String?;
              if (url != null) launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
            },
          ),
        const Divider(),
        const ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.fact_check_outlined),
          title: Text("Manifesto promise tracker"),
          subtitle: Text("No reviewed manifesto promises are published yet."),
        ),
      ],
    );
  }

  void _openAll(BuildContext context) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => Scaffold(
        appBar: AppBar(title: Text("Schemes · $stateName")),
        body: ListView(
          children: [
            for (final scheme in schemes)
              ListTile(
                title: Text(scheme["name"] as String? ?? ""),
                subtitle: Text(scheme["department"] as String? ?? ""),
                trailing: const Icon(Icons.open_in_new, size: 18),
                onTap: () {
                  final url = scheme["url"] as String?;
                  if (url != null) launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
                },
              ),
          ],
        ),
      ),
    ));
  }
}

class _SeatCard extends StatelessWidget {
  const _SeatCard({required this.election, required this.parties});

  final Map<String, dynamic> election;
  final List<Map<String, dynamic>> parties;

  static const _colors = <String, Color>{
    "TDP": Color(0xFFE0A020),
    "JSP": Color(0xFF2F6BFF),
    "JNP": Color(0xFF2F6BFF),
    "YSRCP": Color(0xFFE24B4B),
    "BJP": Color(0xFF8E939B),
    "INC": Color(0xFF2E9B57),
    "AAP": Color(0xFF1F8A70),
  };

  String _label(Map<String, dynamic> row) {
    final raw = (row["abbreviation"] as String? ?? row["name"] as String? ?? "").toUpperCase();
    if (raw == "JNP") return "JSP";
    return raw;
  }

  Color _color(String label, int index) {
    return _colors[label] ?? Colors.primaries[index % Colors.primaries.length];
  }

  @override
  Widget build(BuildContext context) {
    final total = parties.fold<int>(0, (sum, row) => sum + ((row["seats"] as num?)?.toInt() ?? 0));
    final kind = election["electionType"] == "lok_sabha" ? "Lok Sabha" : election["electionType"] == "assembly" ? "Assembly election" : "Election";
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text("$kind · ${election["year"]}", style: const TextStyle(fontWeight: FontWeight.w600))),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(color: const Color(0xFFEEF3F7), borderRadius: BorderRadius.circular(12)),
                  child: const Text("Final", style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
            const SizedBox(height: 10),
            LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                return ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    height: 14,
                    width: width,
                    child: Row(
                      children: [
                        for (var index = 0; index < parties.length; index++)
                          Container(
                            width: total == 0 ? 0 : width * ((parties[index]["seats"] as num?)?.toInt() ?? 0) / total,
                            height: 14,
                            color: _color(_label(parties[index]), index),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 10),
            for (var index = 0; index < parties.length; index += 2)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  children: [
                    Expanded(child: _legend(parties[index], index)),
                    Expanded(child: index + 1 < parties.length ? _legend(parties[index + 1], index + 1) : const SizedBox.shrink()),
                  ],
                ),
              ),
            const SizedBox(height: 4),
            Text("$total seats · ${election["name"]}", style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
    );
  }

  Widget _legend(Map<String, dynamic> row, int index) {
    final label = _label(row);
    return Row(
      children: [
        Container(width: 8, height: 8, decoration: BoxDecoration(color: _color(label, index), shape: BoxShape.circle)),
        const SizedBox(width: 6),
        Text(label),
        const Spacer(),
        Text("${(row["seats"] as num?)?.toInt() ?? 0}", style: const TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(width: 12),
      ],
    );
  }
}

class _IncomeTaxCard extends StatelessWidget {
  const _IncomeTaxCard({required this.summary});

  final Map<String, dynamic>? summary;

  @override
  Widget build(BuildContext context) {
    final count = (summary?["filingCount"] as num?)?.toInt();
    final period = summary?["period"] as String? ?? "";
    return Card(
      child: ListTile(
        leading: const Icon(Icons.receipt_long_outlined),
        title: const Text("Income tax e-filing"),
        subtitle: Text(count == null ? "No filing count is stored for this state yet." : "${_grouped(count)} returns filed · $period"),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const IncomeTaxScreen())),
      ),
    );
  }
}

class IncomeTaxScreen extends StatefulWidget {
  const IncomeTaxScreen({super.key});

  @override
  State<IncomeTaxScreen> createState() => _IncomeTaxScreenState();
}

class _IncomeTaxScreenState extends State<IncomeTaxScreen> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic>? _body;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final app = AppScope.of(context);
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final body = await app.client.get("/api/v1/me/income-tax", bearer: app.access);
      if (mounted) setState(() => _body = body);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = _body?["snapshot"] as Map<String, dynamic>?;
    final filing = _body?["stateFiling"] as Map<String, dynamic>?;
    final tabs = (_body?["tabs"] as List? ?? []).cast<Map<String, dynamic>>();
    final count = (filing?["filingCount"] as num?)?.toInt();
    return Scaffold(
      appBar: AppBar(title: const Text("Income tax filing")),
      body: StatusBody(
        loading: _loading,
        error: _error,
        onRetry: _load,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const NoticeBanner("Figures are copied from the public Income Tax e-filing statistics page. This app does not file returns or store taxpayer records."),
            if (count != null)
              Card(
                child: ListTile(
                  title: Text(_grouped(count)),
                  subtitle: Text("Returns filed in your state · ${filing?["period"] ?? ""}"),
                ),
              ),
            if (filing?["note"] != null) Text(filing!["note"] as String),
            for (final tab in tabs) ...[
              const SizedBox(height: 16),
              Text(tab["caption"] as String? ?? "", style: Theme.of(context).textTheme.titleMedium),
              for (final table in (tab["tables"] as List? ?? []).cast<Map<String, dynamic>>()) ...[
                const SizedBox(height: 8),
                Text(table["caption"] as String? ?? "", style: Theme.of(context).textTheme.bodySmall),
                for (final row in (table["rows"] as List? ?? []).cast<Map<String, dynamic>>())
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(row["label"] as String? ?? ""),
                    subtitle: Text(((row["values"] as List?) ?? []).map((value) => value.toString()).join(" · ")),
                  ),
              ],
            ],
            if (snapshot?["sourceUrl"] != null)
              TextButton(
                onPressed: () => launchUrl(Uri.parse(snapshot!["sourceUrl"] as String), mode: LaunchMode.externalApplication),
                child: const Text("Open the source data"),
              ),
          ],
        ),
      ),
    );
  }
}

String _grouped(int value) {
  final text = value.toString();
  final buffer = StringBuffer();
  for (var index = 0; index < text.length; index += 1) {
    final remaining = text.length - index;
    if (index > 0 && remaining % 3 == 0) buffer.write(",");
    buffer.write(text[index]);
  }
  return buffer.toString();
}

class _Stat extends StatelessWidget {
  const _Stat(this.value, this.label);
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        children: [
          Text(value, style: Theme.of(context).textTheme.titleLarge),
          Text(label, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile(this.icon, this.label, this.onTap);
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon),
          const SizedBox(height: 4),
          Text(label, textAlign: TextAlign.center, style: Theme.of(context).textTheme.labelSmall),
        ],
      ),
    );
  }
}
