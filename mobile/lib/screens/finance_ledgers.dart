import "package:flutter/material.dart";
import "package:url_launcher/url_launcher.dart";

import "../core/widgets.dart";
import "../finance/calculators.dart";
import "../finance/finance_store.dart";

class LedgerPage extends StatefulWidget {
  const LedgerPage({super.key, required this.title, required this.storeKey, required this.fields, required this.banner});
  final String title;
  final String storeKey;
  final List<(String, String)> fields;
  final String banner;

  @override
  State<LedgerPage> createState() => _LedgerPageState();
}

class _LedgerPageState extends State<LedgerPage> {
  late final controllers = {for (final field in widget.fields) field.$1: TextEditingController()};

  @override
  void dispose() {
    for (final controller in controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rows = FinanceStore.instance.records(widget.storeKey);
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          NoticeBanner(widget.banner),
          for (final field in widget.fields)
            TextField(
              controller: controllers[field.$1],
              decoration: InputDecoration(labelText: field.$2),
              keyboardType: field.$1 == "name" || field.$1 == "title" ? TextInputType.text : const TextInputType.numberWithOptions(decimal: true),
            ),
          FilledButton(
            onPressed: () async {
              final row = <String, dynamic>{"id": DateTime.now().millisecondsSinceEpoch.toString(), "date": DateTime.now().toIso8601String()};
              for (final field in widget.fields) {
                row[field.$1] = controllers[field.$1]!.text;
              }
              await FinanceStore.instance.addRecord(widget.storeKey, row);
              setState(() {});
            },
            child: const Text("Save on this phone"),
          ),
          for (final row in rows)
            ListTile(
              title: Text(widget.fields.map((field) => "${field.$2}: ${row[field.$1]}").join(" · ")),
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline),
                onPressed: () async {
                  await FinanceStore.instance.removeRecord(widget.storeKey, "${row["id"]}");
                  setState(() {});
                },
              ),
            ),
        ],
      ),
    );
  }
}

class JobComparePage extends StatefulWidget {
  const JobComparePage({super.key});
  @override
  State<JobComparePage> createState() => _JobComparePageState();
}

class _JobComparePageState extends State<JobComparePage> {
  final offers = List.generate(2, (_) => {"ctc": TextEditingController(), "take": TextEditingController(), "hours": TextEditingController(text: "40")});

  @override
  void dispose() {
    for (final offer in offers) {
      offer["ctc"]!.dispose();
      offer["take"]!.dispose();
      offer["hours"]!.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("Compare offers")),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const NoticeBanner("Highest CTC is not automatically the best offer. Hours and take-home are shown separately. Stored only while this screen is open unless you screenshot it."),
          for (var i = 0; i < offers.length; i++) ...[
            Text("Offer ${i + 1}", style: Theme.of(context).textTheme.titleMedium),
            TextField(controller: offers[i]["ctc"], keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: "Annual CTC")),
            TextField(controller: offers[i]["take"], keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: "Monthly take-home")),
            TextField(controller: offers[i]["hours"], keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: "Hours / week")),
          ],
          TextButton(
            onPressed: offers.length >= 4
                ? null
                : () => setState(() => offers.add({"ctc": TextEditingController(), "take": TextEditingController(), "hours": TextEditingController(text: "40")})),
            child: const Text("Add offer"),
          ),
          for (var i = 0; i < offers.length; i++)
            Builder(
              builder: (context) {
                final take = double.tryParse(offers[i]["take"]!.text.replaceAll(",", "")) ?? 0;
                final hours = double.tryParse(offers[i]["hours"]!.text) ?? 40;
                final hourly = hours == 0 ? 0 : take / (hours * 52 / 12);
                return Text("Offer ${i + 1} effective hourly ${inr(hourly)} from take-home, not CTC.");
              },
            ),
        ],
      ),
    );
  }
}

class TaxPlanPage extends StatelessWidget {
  const TaxPlanPage({super.key});

  @override
  Widget build(BuildContext context) {
    final profile = FinanceStore.instance.profile;
    final ctc = profile["ctc"] as num? ?? 0;
    final take = profile["takeHome"] as num? ?? 0;
    return Scaffold(
      appBar: AppBar(title: const Text("Tax plan")),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const NoticeBanner("Uses the salary profile on this phone. Not an ITR. Confirm on the e-filing portal."),
          if (ctc == 0) const Text("Add a salary profile first.") else ...[
            Text("Annual CTC on file ${inr(ctc)}"),
            Text("Monthly take-home on file ${inr(take)}"),
            const Text("Open the Income tax and Old vs new regime calculators for the FY 2025-26 estimate this app uses."),
          ],
          TextButton(
            onPressed: () => launchUrl(Uri.parse("https://www.incometax.gov.in/iec/foportal/"), mode: LaunchMode.inAppBrowserView),
            child: const Text("Open e-filing portal"),
          ),
        ],
      ),
    );
  }
}

class HolidayPage extends StatelessWidget {
  const HolidayPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("Holidays")),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const NoticeBanner("Only fixed all-India dates are listed. Festival dates and state gazettes change. Confirm on the official calendar for your employer."),
          const ListTile(title: Text("26 Jan"), subtitle: Text("Republic Day")),
          const ListTile(title: Text("15 Aug"), subtitle: Text("Independence Day")),
          const ListTile(title: Text("2 Oct"), subtitle: Text("Gandhi Jayanti")),
          const ListTile(title: Text("25 Dec"), subtitle: Text("Christmas")),
          TextButton(
            onPressed: () => launchUrl(Uri.parse("https://www.india.gov.in/calendar"), mode: LaunchMode.inAppBrowserView),
            child: const Text("India.gov.in calendar"),
          ),
        ],
      ),
    );
  }
}

class ReminderPage extends StatefulWidget {
  const ReminderPage({super.key});
  @override
  State<ReminderPage> createState() => _ReminderPageState();
}

class _ReminderPageState extends State<ReminderPage> {
  final _title = TextEditingController();
  final _day = TextEditingController(text: "1");

  @override
  void dispose() {
    _title.dispose();
    _day.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rows = FinanceStore.instance.records("reminders");
    return Scaffold(
      appBar: AppBar(title: const Text("Reminders")),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const NoticeBanner("These are notes on this phone. They are not push notifications until a later release."),
          TextField(controller: _title, decoration: const InputDecoration(labelText: "Reminder")),
          TextField(controller: _day, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: "Day of month")),
          FilledButton(
            onPressed: () async {
              if (_title.text.trim().isEmpty) return;
              await FinanceStore.instance.addRecord("reminders", {"id": DateTime.now().millisecondsSinceEpoch.toString(), "title": _title.text.trim(), "day": _day.text});
              _title.clear();
              setState(() {});
            },
            child: const Text("Save"),
          ),
          for (final row in rows)
            ListTile(
              title: Text("${row["title"]}"),
              subtitle: Text("Day ${row["day"]}"),
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline),
                onPressed: () async {
                  await FinanceStore.instance.removeRecord("reminders", "${row["id"]}");
                  setState(() {});
                },
              ),
            ),
        ],
      ),
    );
  }
}

class NetWorthPage extends StatelessWidget {
  const NetWorthPage({super.key});

  @override
  Widget build(BuildContext context) {
    double sum(String key, String field) => FinanceStore.instance.records(key).fold<double>(0, (total, row) => total + (double.tryParse("${row[field]}") ?? 0));
    final assets = sum("assets", "amount");
    final debts = sum("loans", "outstanding");
    return Scaffold(
      appBar: AppBar(title: const Text("Net worth")),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const NoticeBanner("Assets minus loans you logged. Bank logins are not used."),
          Text("Assets ${inr(assets)}"),
          Text("Loans outstanding ${inr(debts)}"),
          Text("Net ${inr(assets - debts)}", style: Theme.of(context).textTheme.titleLarge),
        ],
      ),
    );
  }
}
