import "package:flutter/material.dart";

import "../core/widgets.dart";
import "../finance/finance_store.dart";

class ExpenseToolPage extends StatefulWidget {
  const ExpenseToolPage({super.key});
  @override
  State<ExpenseToolPage> createState() => _ExpenseToolPageState();
}

class _ExpenseToolPageState extends State<ExpenseToolPage> {
  final _amount = TextEditingController();
  String _category = "Food";

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final items = FinanceStore.instance.expenses;
    final month = DateTime.now();
    final total = items.where((item) {
      final date = DateTime.tryParse("${item["date"]}");
      return date != null && date.year == month.year && date.month == month.month;
    }).fold<double>(0, (sum, item) => sum + (item["amount"] as num? ?? 0));
    return Scaffold(
      appBar: AppBar(title: const Text("Expenses")),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const NoticeBanner("Expenses are stored only on this phone. Bank accounts are not connected."),
          Text("This month: ₹${total.round()}"),
          TextField(controller: _amount, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: "Amount")),
          DropdownButton<String>(
            value: _category,
            isExpanded: true,
            items: [
              for (final item in const ["Food", "Groceries", "Rent", "Transport", "Fuel", "Shopping", "Healthcare", "EMI", "Subscriptions", "Other"])
                DropdownMenuItem(value: item, child: Text(item)),
            ],
            onChanged: (value) => setState(() => _category = value ?? _category),
          ),
          FilledButton(
            onPressed: () async {
              final amount = double.tryParse(_amount.text.replaceAll(",", ""));
              if (amount == null || amount <= 0) return;
              await FinanceStore.instance.addExpense({"id": DateTime.now().millisecondsSinceEpoch.toString(), "amount": amount, "category": _category, "date": DateTime.now().toIso8601String()});
              _amount.clear();
              setState(() {});
            },
            child: const Text("Add expense"),
          ),
          for (final item in items.take(40))
            ListTile(
              title: Text("₹${item["amount"]} · ${item["category"]}"),
              subtitle: Text("${item["date"]}".split("T").first),
              trailing: IconButton(icon: const Icon(Icons.delete_outline), onPressed: () async {
                await FinanceStore.instance.removeExpense("${item["id"]}");
                setState(() {});
              }),
            ),
        ],
      ),
    );
  }
}

class WorkHoursPage extends StatefulWidget {
  const WorkHoursPage({super.key});
  @override
  State<WorkHoursPage> createState() => _WorkHoursPageState();
}

class _WorkHoursPageState extends State<WorkHoursPage> {
  DateTime? _started;

  @override
  Widget build(BuildContext context) {
    final sessions = FinanceStore.instance.sessions;
    return Scaffold(
      appBar: AppBar(title: const Text("Working hours")),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const NoticeBanner("This is a personal log. It is not sent to an employer and is not legal overtime."),
          FilledButton(
            onPressed: () async {
              if (_started == null) {
                setState(() => _started = DateTime.now());
                return;
              }
              await FinanceStore.instance.addSession({
                "id": DateTime.now().millisecondsSinceEpoch.toString(),
                "start": _started!.toIso8601String(),
                "end": DateTime.now().toIso8601String(),
                "minutes": DateTime.now().difference(_started!).inMinutes,
              });
              setState(() => _started = null);
            },
            child: Text(_started == null ? "Start work" : "End work"),
          ),
          if (_started != null) Text("Started ${_started!.hour}:${_started!.minute.toString().padLeft(2, "0")}"),
          for (final row in sessions.take(30)) ListTile(title: Text("${row["minutes"]} minutes"), subtitle: Text("${row["start"]}".split("T").first)),
        ],
      ),
    );
  }
}

class LeaveToolPage extends StatefulWidget {
  const LeaveToolPage({super.key});
  @override
  State<LeaveToolPage> createState() => _LeaveToolPageState();
}

class _LeaveToolPageState extends State<LeaveToolPage> {
  final _days = TextEditingController(text: "1");
  String _type = "Casual leave";

  @override
  void dispose() {
    _days.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final used = FinanceStore.instance.leaves.fold<double>(0, (sum, item) => sum + (item["days"] as num? ?? 0));
    return Scaffold(
      appBar: AppBar(title: const Text("Leave")),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const NoticeBanner("Personal tracker only. This is not an employer leave system."),
          Text("Days logged: ${used.round()}"),
          DropdownButton<String>(
            value: _type,
            isExpanded: true,
            items: [for (final item in const ["Casual leave", "Sick leave", "Earned leave", "Unpaid leave", "Other"]) DropdownMenuItem(value: item, child: Text(item))],
            onChanged: (value) => setState(() => _type = value ?? _type),
          ),
          TextField(controller: _days, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: "Days")),
          FilledButton(
            onPressed: () async {
              await FinanceStore.instance.addLeave({"id": DateTime.now().millisecondsSinceEpoch.toString(), "type": _type, "days": double.tryParse(_days.text) ?? 1, "date": DateTime.now().toIso8601String()});
              setState(() {});
            },
            child: const Text("Log leave"),
          ),
          for (final row in FinanceStore.instance.leaves) ListTile(title: Text("${row["type"]} · ${row["days"]} day(s)")),
        ],
      ),
    );
  }
}

class SalaryProfilePage extends StatefulWidget {
  const SalaryProfilePage({super.key});
  @override
  State<SalaryProfilePage> createState() => _SalaryProfilePageState();
}

class _SalaryProfilePageState extends State<SalaryProfilePage> {
  late final _ctc = TextEditingController(text: "${FinanceStore.instance.profile["ctc"] ?? ""}");
  late final _gross = TextEditingController(text: "${FinanceStore.instance.profile["gross"] ?? ""}");
  late final _takeHome = TextEditingController(text: "${FinanceStore.instance.profile["takeHome"] ?? ""}");
  late final _payDay = TextEditingController(text: "${FinanceStore.instance.profile["payDay"] ?? "1"}");

  @override
  void dispose() {
    _ctc.dispose();
    _gross.dispose();
    _takeHome.dispose();
    _payDay.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("Salary profile")),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const NoticeBanner("Optional. Stored on this phone. Not shown on your public profile or Home feed."),
          TextField(controller: _ctc, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: "Annual CTC")),
          TextField(controller: _gross, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: "Monthly gross")),
          TextField(controller: _takeHome, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: "Monthly take-home")),
          TextField(controller: _payDay, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: "Salary day of month (1–28)")),
          FilledButton(
            onPressed: () async {
              final nav = Navigator.of(context);
              await FinanceStore.instance.updateProfile({
                "ctc": double.tryParse(_ctc.text.replaceAll(",", "")),
                "gross": double.tryParse(_gross.text.replaceAll(",", "")),
                "takeHome": double.tryParse(_takeHome.text.replaceAll(",", "")),
                "payDay": int.tryParse(_payDay.text) ?? 1,
              });
              nav.pop();
            },
            child: const Text("Save on this phone"),
          ),
        ],
      ),
    );
  }
}
